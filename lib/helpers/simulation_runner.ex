defmodule RendevousHashTopology.Helpers.SimulationRunner do
  @moduledoc """
  Helper module to run common simulation scenarios.
  """

  alias RendevousHashTopology.ComputeNode
  alias RendevousHashTopology.Helpers.NodeImpactSimulator

  @doc """
  Runs a complete simulation with the given parameters.
  """
  def run_simulation(opts \\ []) do
    # Default parameters for realistic datacenter simulation
    num_regions = Keyword.get(opts, :num_regions, 4)
    zones_per_region = Keyword.get(opts, :zones_per_region, 3)
    nodes_per_zone = Keyword.get(opts, :nodes_per_zone, 4)
    num_items = Keyword.get(opts, :num_items, 1000)
    num_replicas = Keyword.get(opts, :num_replicas, 3)
    nodes_to_add = Keyword.get(opts, :nodes_to_add)
    nodes_to_remove = Keyword.get(opts, :nodes_to_remove)

    # Generate realistic datacenter topology
    nodes = generate_datacenter_topology(num_regions, zones_per_region, nodes_per_zone)
    item_ids = generate_items(num_items)

    total_nodes = length(nodes)
    IO.puts("Setting up geo-distributed simulation:")

    IO.puts(
      "  #{num_regions} regions × #{zones_per_region} zones × #{nodes_per_zone} nodes = #{total_nodes} total nodes"
    )

    IO.puts("  #{num_items} items, #{num_replicas} replicas per item")

    # Create initial simulation
    sim =
      NodeImpactSimulator.new(nodes, num_replicas)
      |> NodeImpactSimulator.add_items(item_ids)

    # Determine what type of simulation to run
    cond do
      nodes_to_remove != nil ->
        IO.puts("Initial setup complete. Analyzing impact of removing nodes...")
        impact = NodeImpactSimulator.remove_nodes(sim, nodes_to_remove)
        NodeImpactSimulator.generate_report(sim, impact)
        {:ok, sim, impact}

      nodes_to_add != nil ->
        IO.puts("Initial setup complete. Analyzing impact of adding nodes...")
        impact = NodeImpactSimulator.add_nodes(sim, nodes_to_add)
        NodeImpactSimulator.generate_report(sim, impact)
        {:ok, sim, impact}

      true ->
        # Default behavior - add some nodes from different regions
        default_nodes_to_add = [
          ComputeNode.new("r5", "az1", 1),
          ComputeNode.new("r5", "az2", 1)
        ]

        IO.puts("Initial setup complete. Analyzing impact of adding nodes...")
        impact = NodeImpactSimulator.add_nodes(sim, default_nodes_to_add)
        NodeImpactSimulator.generate_report(sim, impact)
        {:ok, sim, impact}
    end
  end

  @doc """
  Runs multiple simulations to analyze the relationship between
  cluster size and movement percentage in geo-distributed systems.
  """
  def analyze_scaling_impact(opts \\ []) do
    base_regions = Keyword.get(opts, :base_regions, 2)
    max_regions = Keyword.get(opts, :max_regions, 8)
    zones_per_region = Keyword.get(opts, :zones_per_region, 3)
    nodes_per_zone = Keyword.get(opts, :nodes_per_zone, 2)
    num_items = Keyword.get(opts, :num_items, 1000)
    num_replicas = Keyword.get(opts, :num_replicas, 3)

    IO.puts("\n=== Geo-Distributed Scaling Impact Analysis ===")
    IO.puts("Regions\tNodes\tMovement%\tCross-Region%")

    base_regions..max_regions
    |> Enum.map(fn num_regions ->
      nodes = generate_datacenter_topology(num_regions, zones_per_region, nodes_per_zone)
      item_ids = generate_items(num_items)
      total_nodes = length(nodes)

      sim =
        NodeImpactSimulator.new(nodes, num_replicas)
        |> NodeImpactSimulator.add_items(item_ids)

      # Add a new region with 1 zone and 1 node
      new_node = ComputeNode.new("new_region", "az1", 1)
      impact = NodeImpactSimulator.add_nodes(sim, [new_node])

      cross_region_pct = impact.new_distribution.geographic_analysis.cross_region_percentage

      IO.puts(
        "#{num_regions}\t#{total_nodes}\t#{Float.round(impact.movement_percentage, 2)}%\t\t#{Float.round(cross_region_pct, 1)}%"
      )

      {num_regions, total_nodes, impact.movement_percentage, cross_region_pct}
    end)
  end

  @doc """
  Analyzes the impact of different replication strategies on geo-distribution.
  """
  def analyze_replication_strategies(opts \\ []) do
    num_regions = Keyword.get(opts, :num_regions, 4)
    zones_per_region = Keyword.get(opts, :zones_per_region, 3)
    nodes_per_zone = Keyword.get(opts, :nodes_per_zone, 3)
    num_items = Keyword.get(opts, :num_items, 1000)

    nodes = generate_datacenter_topology(num_regions, zones_per_region, nodes_per_zone)
    item_ids = generate_items(num_items)

    IO.puts("\n=== Replication Strategy Analysis ===")
    IO.puts("Replicas\tMovement%\tCross-Region%\tCross-Zone%")

    # Start from 2 replicas since sort_by_optimum_storage_resiliency requires >= 2
    [2, 3, 4, 5, 6]
    |> Enum.each(fn replicas ->
      sim =
        NodeImpactSimulator.new(nodes, replicas)
        |> NodeImpactSimulator.add_items(item_ids)

      new_node = ComputeNode.new("new_region", "az1", 1)
      impact = NodeImpactSimulator.add_nodes(sim, [new_node])

      geo_analysis = impact.new_distribution.geographic_analysis

      IO.puts(
        "#{replicas}\t\t#{Float.round(impact.movement_percentage, 2)}%\t\t#{Float.round(geo_analysis.cross_region_percentage, 1)}%\t\t#{Float.round(geo_analysis.cross_zone_percentage, 1)}%"
      )
    end)
  end

  # Helper functions for generating test data

  defp generate_datacenter_topology(num_regions, zones_per_region, nodes_per_zone) do
    for region_idx <- 1..num_regions,
        zone_idx <- 1..zones_per_region,
        node_idx <- 1..nodes_per_zone do
      ComputeNode.new("r#{region_idx}", "az#{zone_idx}", node_idx)
    end
  end

  defp generate_items(count) do
    1..count
    |> Enum.map(fn i ->
      "item_#{i}"
    end)
  end
end
