defmodule RendevousHashTopologyTest do
  use ExUnit.Case
  doctest RendevousHashTopology
  alias RendevousHashTopology.ComputeNode

  @e RendevousHashTopology.Elixir
  @n RendevousHashTopology.Native

  test "sort_by_optimum_storage_resiliency/2 works consistently across Elixir and Rust" do
    datacenters =
      for region <- ["AMS", "DUB", "NYC", "CGN"],
          az <- ["AZ_1", "AZ_2", "AZ_3"],
          id <- Range.new(1, 4) do
        ComputeNode.new(region, az, id)
      end

    bucket_hashes = RendevousHash.pre_compute_list(datacenters)

    rendevouz_hashes = RendevousHash.list(bucket_hashes, "test_key")

    elix_result =
      @e.sort_by_optimum_storage_resiliency(rendevouz_hashes, length(rendevouz_hashes))

    rust_result =
      @n.sort_by_optimum_storage_resiliency(rendevouz_hashes, length(rendevouz_hashes))

    assert elix_result == rust_result
  end

  test "sort_by_optimum_storage_resiliency/2 is idempotent" do
    datacenters =
      for region <- ["AMS", "DUB", "NYC", "CGN"],
          az <- ["AZ_1", "AZ_2", "AZ_3"],
          id <- Range.new(1, 4) do
        ComputeNode.new(region, az, id)
      end

    bucket_hashes = RendevousHash.pre_compute_list(datacenters)

    rendevouz_hashes = RendevousHash.list(bucket_hashes, "test_key")

    once =
      rendevouz_hashes
      |> @e.sort_by_optimum_storage_resiliency(length(rendevouz_hashes))

    twice =
      once
      |> @e.sort_by_optimum_storage_resiliency(length(rendevouz_hashes))

    # if twice is like once, then three times should also be like once
    assert once == twice
  end

  test "sort_by_optimum_storage_resiliency/2 fallback to same-region same-zone when different-zone unavailable" do
    # Edge case: Primary region only has nodes in the same zone
    # This tests the fallback behavior when find_same_region_replica returns nil
    nodes = [
      # Primary (R1-Z1)
      ComputeNode.new("R1", "Z1", 1),
      # Same region, same zone (fallback choice)
      ComputeNode.new("R1", "Z1", 2),
      # Same region, same zone
      ComputeNode.new("R1", "Z1", 3),
      # Different region
      ComputeNode.new("R2", "Z1", 1),
      # Different region
      ComputeNode.new("R3", "Z1", 1),
      # Different region
      ComputeNode.new("R4", "Z1", 1)
    ]

    replica_count = 3

    elix_result = @e.sort_by_optimum_storage_resiliency(nodes, replica_count)
    rust_result = @n.sort_by_optimum_storage_resiliency(nodes, replica_count)

    # Both implementations should produce identical results
    assert elix_result == rust_result

    # Verify the result has the expected structure
    # Primary + 3 replicas
    assert length(elix_result) == replica_count + 1

    # Extract regions from the result
    result_regions = elix_result |> Enum.map(& &1.region) |> Enum.uniq()

    # Should achieve cross-region distribution (multiple regions)
    assert length(result_regions) > 1

    # Should include the primary's region (R1) for same-region replica
    assert "R1" in result_regions

    # First replica should be in same region as primary (even if same zone)
    primary = List.first(elix_result)
    first_replica = Enum.at(elix_result, 1)

    assert primary.region == "R1"
    # Same-region replica (fallback behavior)
    assert first_replica.region == "R1"

    # Verify we get different regions for remaining replicas
    remaining_replicas = Enum.drop(elix_result, 2)
    remaining_regions = remaining_replicas |> Enum.map(& &1.region) |> Enum.uniq()

    # Should have replicas in different regions (not all in R1)
    assert length(remaining_regions) >= 1
    assert Enum.any?(remaining_regions, fn region -> region != "R1" end)
  end

  test "sort_by_optimum_storage_resiliency/2 prefers different-zone when available" do
    # Normal case: Primary region has nodes in different zones
    # This verifies the preferred behavior still works
    nodes = [
      # Primary (R1-Z1)
      ComputeNode.new("R1", "Z1", 1),
      # Same region, different zone (preferred choice)
      ComputeNode.new("R1", "Z2", 1),
      # Same region, same zone
      ComputeNode.new("R1", "Z1", 2),
      # Different region
      ComputeNode.new("R2", "Z1", 1),
      # Different region
      ComputeNode.new("R3", "Z1", 1)
    ]

    replica_count = 2

    elix_result = @e.sort_by_optimum_storage_resiliency(nodes, replica_count)
    rust_result = @n.sort_by_optimum_storage_resiliency(nodes, replica_count)

    # Both implementations should produce identical results
    assert elix_result == rust_result

    # Verify we get the preferred same-region, different-zone replica
    primary = List.first(elix_result)
    first_replica = Enum.at(elix_result, 1)

    assert primary.region == "R1"
    assert primary.zone == "Z1"
    # Same region
    assert first_replica.region == "R1"
    # Different zone (preferred)
    assert first_replica.zone == "Z2"
  end
end
