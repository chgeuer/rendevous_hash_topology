defmodule RendevousHashTopology.Helpers.NodeImpactSimulator do
  @moduledoc """
  Simulates the impact of adding/removing nodes in a distributed system
  using rendezvous hashing for data placement.
  """

  defstruct [
    :nodes,
    :pre_hashed_nodes,
    :num_replicas,
    :item_placements
  ]

  @doc """
  Creates a new simulation with the given nodes and replica count.
  """
  def new(nodes, num_replicas) do
    pre_hashed = RendevousHash.pre_compute_list(nodes)

    %__MODULE__{
      nodes: nodes,
      pre_hashed_nodes: pre_hashed,
      num_replicas: num_replicas,
      item_placements: %{}
    }
  end

  @doc """
  Adds items to the simulation and computes their initial placement.
  """
  def add_items(%__MODULE__{} = sim, item_ids) do
    placements =
      item_ids
      |> Enum.reduce(%{}, fn item_id, acc ->
        # Get FULL ranked list, not truncated by num_replicas
        ranked_nodes = RendevousHash.list(sim.pre_hashed_nodes, item_id)

        placement =
          if sim.num_replicas >= 2 and length(ranked_nodes) >= 2 do
            ranked_nodes
            |> RendevousHashTopology.sort_by_optimum_storage_resiliency(sim.num_replicas)
            |> Enum.take(sim.num_replicas + 1)
          else
            # For replica_count < 2, just take the nodes as-is (no geo-optimization needed)
            ranked_nodes
            |> Enum.take(sim.num_replicas + 1)
          end

        Map.put(acc, item_id, placement)
      end)

    %{sim | item_placements: Map.merge(sim.item_placements, placements)}
  end

  @doc """
  Simulates adding nodes to the system and returns impact analysis.
  """
  def add_nodes(%__MODULE__{} = sim, new_nodes) do
    updated_nodes = sim.nodes ++ new_nodes
    analyze_node_change(sim, updated_nodes, :add, new_nodes)
  end

  @doc """
  Simulates removing nodes from the system and returns impact analysis.
  """
  def remove_nodes(%__MODULE__{} = sim, nodes_to_remove) do
    updated_nodes = sim.nodes -- nodes_to_remove
    analyze_node_change(sim, updated_nodes, :remove, nodes_to_remove)
  end

  @doc """
  Analyzes the distribution of items across nodes and geographic regions.
  """
  def analyze_distribution(%__MODULE__{} = sim) do
    {primary_counts, replica_counts} =
      sim.item_placements
      |> Enum.reduce({%{}, %{}}, fn {_item_id, [primary | replicas]}, {p_acc, r_acc} ->
        # Count primaries by node
        p_acc = Map.update(p_acc, primary, 1, &(&1 + 1))

        # Count replicas by node
        r_acc =
          replicas
          |> Enum.reduce(r_acc, fn replica, acc ->
            Map.update(acc, replica, 1, &(&1 + 1))
          end)

        {p_acc, r_acc}
      end)

    # Analyze geographic distribution
    geo_analysis = analyze_geographic_distribution(sim.item_placements)

    total_items = map_size(sim.item_placements)
    num_nodes = length(sim.nodes)
    expected_primaries_per_node = total_items / num_nodes
    expected_replicas_per_node = total_items * sim.num_replicas / num_nodes

    %{
      total_items: total_items,
      num_nodes: num_nodes,
      expected_primaries_per_node: expected_primaries_per_node,
      expected_replicas_per_node: expected_replicas_per_node,
      primary_distribution: primary_counts,
      replica_distribution: replica_counts,
      primary_variance: calculate_variance(primary_counts, expected_primaries_per_node),
      replica_variance: calculate_variance(replica_counts, expected_replicas_per_node),
      geographic_analysis: geo_analysis
    }
  end

  @doc """
  Generates a comprehensive report of the simulation results.
  """
  def generate_report(initial_sim, impact_analysis) do
    initial_dist = analyze_distribution(initial_sim)

    IO.puts("""

    === Geo-Distributed System Node Impact Report ===

    Initial System Configuration:
    - Total Nodes: #{initial_dist.num_nodes}
    - Total Items: #{initial_dist.total_items}
    - Replicas per Item: #{initial_sim.num_replicas}
    - Regions: #{initial_dist.geographic_analysis.total_regions}
    - Zones: #{initial_dist.geographic_analysis.total_zones}
    - Expected Primaries per Node: #{Float.round(initial_dist.expected_primaries_per_node, 2)}
    - Expected Replicas per Node: #{Float.round(initial_dist.expected_replicas_per_node, 2)}

    Initial Distribution Quality:
    - Primary Variance: #{Float.round(initial_dist.primary_variance, 4)}
    - Replica Variance: #{Float.round(initial_dist.replica_variance, 4)}
    - Cross-Region Coverage: #{Float.round(initial_dist.geographic_analysis.cross_region_percentage, 1)}%
    - Cross-Zone Coverage: #{Float.round(initial_dist.geographic_analysis.cross_zone_percentage, 1)}%

    Node Change Impact:
    - Change Type: #{impact_analysis.change_type}
    - Nodes Changed: #{format_node_list(impact_analysis.changed_nodes)}
    - Items Requiring Movement: #{impact_analysis.items_to_move}
    - Movement Percentage: #{Float.round(impact_analysis.movement_percentage, 2)}%

    Post-Change System:
    - New Node Count: #{length(impact_analysis.new_system.nodes)}
    - Primary Variance: #{Float.round(impact_analysis.new_distribution.primary_variance, 4)}
    - Replica Variance: #{Float.round(impact_analysis.new_distribution.replica_variance, 4)}
    - Cross-Region Coverage: #{Float.round(impact_analysis.new_distribution.geographic_analysis.cross_region_percentage, 1)}%
    - Cross-Zone Coverage: #{Float.round(impact_analysis.new_distribution.geographic_analysis.cross_zone_percentage, 1)}%

    Geographic Resilience Analysis:
    - Items Improved Geo-Distribution: #{impact_analysis.geo_improvement_count}
    - Items Degraded Geo-Distribution: #{impact_analysis.geo_degradation_count}

    Movement Details:
    """)

    # Show some example movements with geographic context
    impact_analysis.movement_details
    |> Enum.take(5)
    |> Enum.each(fn {item_id, old_placement, new_placement} ->
      old_regions = old_placement |> Enum.map(& &1.region) |> Enum.uniq()
      new_regions = new_placement |> Enum.map(& &1.region) |> Enum.uniq()

      IO.puts("  #{item_id}:")
      IO.puts("    Old: #{format_placement_geo(old_placement)} (#{length(old_regions)} regions)")
      IO.puts("    New: #{format_placement_geo(new_placement)} (#{length(new_regions)} regions)")
    end)

    if length(impact_analysis.movement_details) > 5 do
      IO.puts("  ... and #{length(impact_analysis.movement_details) - 5} more")
    end
  end

  # Private functions

  defp analyze_node_change(sim, updated_nodes, change_type, changed_nodes) do
    # Create new simulation with updated nodes
    new_sim = new(updated_nodes, sim.num_replicas)

    # Recompute placements for all items
    item_ids = Map.keys(sim.item_placements)
    new_sim = add_items(new_sim, item_ids)

    # Find items that need to move
    movement_details =
      sim.item_placements
      |> Enum.filter(fn {item_id, old_placement} ->
        new_placement = Map.get(new_sim.item_placements, item_id)
        old_placement != new_placement
      end)
      |> Enum.map(fn {item_id, old_placement} ->
        new_placement = Map.get(new_sim.item_placements, item_id)
        {item_id, old_placement, new_placement}
      end)

    # Analyze geographic distribution changes
    {geo_improvement_count, geo_degradation_count} =
      analyze_geographic_changes(movement_details)

    items_to_move = length(movement_details)
    total_items = map_size(sim.item_placements)
    movement_percentage = items_to_move / total_items * 100

    %{
      change_type: change_type,
      changed_nodes: changed_nodes,
      old_system: analyze_distribution(sim),
      new_system: new_sim,
      new_distribution: analyze_distribution(new_sim),
      items_to_move: items_to_move,
      movement_percentage: movement_percentage,
      movement_details: movement_details,
      geo_improvement_count: geo_improvement_count,
      geo_degradation_count: geo_degradation_count
    }
  end

  defp analyze_geographic_distribution(item_placements) do
    {cross_region_count, cross_zone_count, total_regions, total_zones} =
      item_placements
      |> Enum.reduce({0, 0, MapSet.new(), MapSet.new()}, fn {_item_id, placement},
                                                            {cr_acc, cz_acc, regions_acc,
                                                             zones_acc} ->
        regions = placement |> Enum.map(& &1.region) |> Enum.uniq()
        zones = placement |> Enum.map(&{&1.region, &1.zone}) |> Enum.uniq()

        all_regions =
          placement |> Enum.reduce(regions_acc, fn node, acc -> MapSet.put(acc, node.region) end)

        all_zones =
          placement
          |> Enum.reduce(zones_acc, fn node, acc -> MapSet.put(acc, {node.region, node.zone}) end)

        is_cross_region = length(regions) > 1
        is_cross_zone = length(zones) > 1

        cr_count = if is_cross_region, do: cr_acc + 1, else: cr_acc
        cz_count = if is_cross_zone, do: cz_acc + 1, else: cz_acc

        {cr_count, cz_count, all_regions, all_zones}
      end)

    total_items = map_size(item_placements)

    %{
      cross_region_count: cross_region_count,
      cross_zone_count: cross_zone_count,
      cross_region_percentage: cross_region_count / total_items * 100,
      cross_zone_percentage: cross_zone_count / total_items * 100,
      total_regions: MapSet.size(total_regions),
      total_zones: MapSet.size(total_zones)
    }
  end

  defp analyze_geographic_changes(movement_details) do
    movement_details
    |> Enum.reduce({0, 0}, fn {_item_id, old_placement, new_placement},
                              {improvement_acc, degradation_acc} ->
      old_regions = old_placement |> Enum.map(& &1.region) |> Enum.uniq() |> length()
      new_regions = new_placement |> Enum.map(& &1.region) |> Enum.uniq() |> length()

      cond do
        new_regions > old_regions -> {improvement_acc + 1, degradation_acc}
        new_regions < old_regions -> {improvement_acc, degradation_acc + 1}
        true -> {improvement_acc, degradation_acc}
      end
    end)
  end

  defp format_node_list(nodes) do
    Enum.map_join(nodes, ", ", &to_string/1)
  end

  defp format_placement_geo(placement) do
    Enum.map_join(placement, ", ", &to_string/1)
  end

  defp calculate_variance(distribution, expected_value) do
    values = Map.values(distribution)
    n = length(values)

    if n == 0 do
      0.0
    else
      mean_deviation_squared =
        values
        |> Enum.map(fn x -> :math.pow(x - expected_value, 2) end)
        |> Enum.sum()

      mean_deviation_squared / n
    end
  end
end
