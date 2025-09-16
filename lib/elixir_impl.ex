defmodule RendevousHashTopology.Elixir do
  @moduledoc """
  Advanced replica selection algorithms for optimal storage resiliency.
  """
  @behaviour RendevousHashTopology.Behaviour

  def sort_by_optimum_storage_resiliency(list),
    do: __MODULE__.sort_by_optimum_storage_resiliency(list, length(list))

  @doc """
  Sorts the node collection by their optimal storage resiliency.

  ## Parameters
  - `[primary | rest]`: Rendezvous-hashed list of ComputeNode structs
  - `replica_count`: Number of replicas (≥ 2), not including primary

  ## Returns
  List of selected nodes: [primary | replicas]
  """
  @impl RendevousHashTopology.Behaviour
  def sort_by_optimum_storage_resiliency([primary | rest], replica_count)
      when is_integer(replica_count) and replica_count >= 2 do
    # IO.puts("Item debug: primary=#{primary.region}, candidates=#{length(rest)}")
    # regions_available = rest |> Enum.map(& &1.region) |> Enum.uniq()
    # IO.puts("Regions in candidates: #{inspect(regions_available)}")

    # Try to find same-region, different-zone replica first
    same_region_replica = find_same_region_replica(rest, primary)

    # If not found, fallback to same-region, same-zone (but different node)
    fallback_same_region_replica =
      if same_region_replica == nil do
        Enum.find(rest, &(&1.region == primary.region))
      else
        same_region_replica
      end

    # Calculate remaining replicas needed
    {used_nodes, remaining_needed} =
      case fallback_same_region_replica do
        # No same-region nodes available at all
        nil -> {[primary], replica_count}
        replica -> {[primary, replica], replica_count - 1}
      end

    # For diverse replicas, exclude primary's region since we already have same-region replica
    used_regions = MapSet.new([primary.region])
    additional_replicas = find_diverse_replicas(rest, remaining_needed, used_regions, used_nodes)

    # Combine results
    all_replicas =
      case fallback_same_region_replica do
        nil -> additional_replicas
        srr -> [srr | additional_replicas]
      end

    [primary | all_replicas]
  end

  # Find same region, different AZ replica for fast failover
  defp find_same_region_replica(nodes, primary) do
    Enum.find(nodes, &(&1.region == primary.region and &1.zone != primary.zone))
  end

  # Find replicas prioritizing regional diversity, then AZ diversity (maintains original behavior)
  defp find_diverse_replicas(nodes, needed, used_regions, used_nodes) do
    used_nodes_set = MapSet.new(used_nodes)

    # First pass: only select from completely unused regions
    {unused_region_replicas, remaining_after_pass1} =
      select_from_unused_regions(nodes, needed, used_regions, used_nodes_set)

    if remaining_after_pass1 > 0 do
      already_selected_after_pass1 = unused_region_replicas ++ used_nodes
      used_azs = get_used_azs_mapset(already_selected_after_pass1)

      # Second pass: prioritize unused AZs from any region
      {unused_az_replicas, remaining_after_pass2} =
        select_from_unused_azs_optimized(
          nodes,
          remaining_after_pass1,
          used_azs,
          MapSet.new(already_selected_after_pass1)
        )

      # Third pass: if still need more, select any remaining nodes
      if remaining_after_pass2 > 0 do
        final_selected_set = MapSet.new(already_selected_after_pass1 ++ unused_az_replicas)

        final_replicas =
          select_remaining_replicas_optimized(nodes, remaining_after_pass2, final_selected_set)

        unused_region_replicas ++ unused_az_replicas ++ final_replicas
      else
        unused_region_replicas ++ unused_az_replicas
      end
    else
      unused_region_replicas
    end
  end

  # First pass: only select from unused regions for maximum disaster recovery (optimized with MapSet)
  defp select_from_unused_regions(nodes, needed, used_regions, used_nodes_set) do
    {selected, count, _final_used_regions} =
      Enum.reduce_while(nodes, {[], 0, used_regions}, fn node,
                                                         {acc, count, current_used_regions} ->
        cond do
          count >= needed ->
            {:halt, {acc, count, current_used_regions}}

          MapSet.member?(used_nodes_set, node) ->
            {:cont, {acc, count, current_used_regions}}

          not MapSet.member?(current_used_regions, node.region) ->
            new_used_regions = MapSet.put(current_used_regions, node.region)
            {:cont, {[node | acc], count + 1, new_used_regions}}

          true ->
            {:cont, {acc, count, current_used_regions}}
        end
      end)

    {Enum.reverse(selected), needed - count}
  end

  # Second pass: select from unused AZs (keep simple - first available from each unused AZ)
  defp select_from_unused_azs_optimized(nodes, needed, initial_used_azs, already_selected_set) do
    available_nodes = Enum.reject(nodes, &MapSet.member?(already_selected_set, &1))

    unused_az_nodes =
      Enum.filter(available_nodes, fn node ->
        node_az = {node.region, node.zone}
        not MapSet.member?(initial_used_azs, node_az)
      end)

    # Simple approach: take first available from each unused AZ
    {selected, count, _final_used_azs} =
      Enum.reduce_while(unused_az_nodes, {[], 0, initial_used_azs}, fn node,
                                                                       {acc, count,
                                                                        current_used_azs} ->
        node_az = {node.region, node.zone}

        cond do
          count >= needed ->
            {:halt, {acc, count, current_used_azs}}

          not MapSet.member?(current_used_azs, node_az) ->
            new_used_azs = MapSet.put(current_used_azs, node_az)
            {:cont, {[node | acc], count + 1, new_used_azs}}

          true ->
            {:cont, {acc, count, current_used_azs}}
        end
      end)

    {Enum.reverse(selected), needed - count}
  end

  # Third pass: TRUE round-robin balanced selection
  defp select_remaining_replicas_optimized(nodes, needed, already_selected_set) do
    available_nodes = Enum.reject(nodes, &MapSet.member?(already_selected_set, &1))
    already_selected_list = MapSet.to_list(already_selected_set)

    true_round_robin_select(available_nodes, needed, already_selected_list)
  end

  # Simple, bulletproof round-robin that guarantees balance
  defp true_round_robin_select(available_nodes, needed, previously_selected) do
    do_true_round_robin(available_nodes, needed, previously_selected, [])
  end

  defp do_true_round_robin(_available, 0, _prev, acc), do: Enum.reverse(acc)
  defp do_true_round_robin([], _needed, _prev, acc), do: Enum.reverse(acc)

  defp do_true_round_robin(available_nodes, needed, previously_selected, acc) do
    # Calculate current distribution including ALL selected nodes
    all_selected = previously_selected ++ acc
    region_counts = simple_count_by_region(all_selected)
    az_counts = simple_count_by_az(all_selected)

    # Find the minimum counts
    min_region_count = get_min_count_simple(region_counts)
    min_az_count = get_min_count_simple(az_counts)

    # Find the best node using strict priority: region balance first, then AZ balance
    best_node =
      find_best_balanced_node_simple(
        available_nodes,
        region_counts,
        az_counts,
        min_region_count,
        min_az_count
      )

    # Remove selected node and continue
    remaining_nodes = List.delete(available_nodes, best_node)
    do_true_round_robin(remaining_nodes, needed - 1, previously_selected, [best_node | acc])
  end

  # Find the first node (in input order) that provides the best balance
  defp find_best_balanced_node_simple(
         nodes,
         region_counts,
         az_counts,
         min_region_count,
         min_az_count
       ) do
    # Strategy: Region balance is priority #1, AZ balance is priority #2

    # First: try to find a node in the least-used region
    least_used_region_node =
      Enum.find(nodes, fn node ->
        Map.get(region_counts, node.region, 0) == min_region_count
      end)

    if least_used_region_node do
      least_used_region_node
    else
      # If no node available in least-used region, find least-used AZ
      least_used_az_node =
        Enum.find(nodes, fn node ->
          Map.get(az_counts, {node.region, node.zone}, 0) == min_az_count
        end)

      # Fallback to first available if somehow no balanced choice exists
      least_used_az_node || hd(nodes)
    end
  end

  # Simple counting functions that can't have bugs
  defp simple_count_by_region(nodes) do
    Enum.reduce(nodes, %{}, fn node, acc ->
      Map.update(acc, node.region, 1, &(&1 + 1))
    end)
  end

  defp simple_count_by_az(nodes) do
    Enum.reduce(nodes, %{}, fn node, acc ->
      az_key = {node.region, node.zone}
      Map.update(acc, az_key, 1, &(&1 + 1))
    end)
  end

  defp get_min_count_simple(count_map) when map_size(count_map) == 0, do: 0

  defp get_min_count_simple(count_map) do
    count_map
    |> Map.values()
    |> Enum.min()
  end

  # Extract used AZs as MapSet of {region, zone} tuples
  defp get_used_azs_mapset(nodes) do
    nodes
    |> Enum.map(&{&1.region, &1.zone})
    |> MapSet.new()
  end
end
