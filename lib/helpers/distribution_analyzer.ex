defmodule RendevousHashTopology.Helpers.DistributionAnalyzer do
  @moduledoc """
  Analysis tools for validating distributed system replication consistency.

  Ensures that replication algorithms maintain consistency across different
  replica counts and provides distribution analysis capabilities.
  """
  @doc """
  Validates that the replication algorithm is consistent across different replica counts.

  Ensures that a shorter replica list is always a prefix of a longer replica list.
  For example, if selecting 3 replicas gives [A, B, C, D], then selecting 2 replicas
  should give [A, B, C] (not some different ordering).

  ## Parameters
  - `nodes`: The rendezvous-hashed list of ComputeNode structs
  - `max_replicas`: Test up to this many replicas (default: min(10, length(nodes)-1))

  ## Returns
  - `{:ok, results}`: All tests passed, returns map of replica_count -> selected_nodes
  - `{:error, details}`: Consistency violation found, with details

  ## Examples
      iex> test_nodes = [%ComputeNode{region: "A", zone: "AZ1", id: 1}, %ComputeNode{region: "B", zone: "AZ1", id: 1}]
      iex> RendevousHash.Helpers.DistributionAnalyzer.validate_consistency(test_nodes)
      {:ok, %{
          2 => [
            %ComputeNode{region: "A", zone: "AZ1", id: 1},
            %ComputeNode{region: "B", zone: "AZ1", id: 1}
          ]
        }
      }
  """
  def validate_consistency(nodes) do
    validate_consistency(nodes, length(nodes))
  end

  defp validate_consistency([], _max_replicas), do: {:error, "Empty node list"}
  defp validate_consistency([_single], _max_replicas), do: {:error, "Need at least 2 nodes"}

  defp validate_consistency(nodes, max_replicas) do
    max_count = max_replicas || min(10, length(nodes) - 1)

    if max_count < 2 do
      {:error, "max_replicas must be >= 2"}
    else
      # Generate results for replica counts 2 through max_count
      results =
        2..max_count
        |> Enum.map(fn replica_count ->
          {replica_count,
           RendevousHashTopology.Elixir.sort_by_optimum_storage_resiliency(nodes, replica_count)}
        end)
        |> Map.new()

      # Check consistency: each shorter list should be prefix of longer lists
      case find_inconsistency(results, 2, max_count) do
        nil -> {:ok, results}
        error -> {:error, error}
      end
    end
  end

  # Check if replica_count N is a prefix of replica_count N+1, N+2, etc.
  defp find_inconsistency(_results, current, max_count) when current >= max_count, do: nil

  defp find_inconsistency(results, current, max_count) do
    current_list = Map.get(results, current)
    current_length = length(current_list)

    # Check all longer lists to see if they start with current_list
    inconsistency =
      (current + 1)..max_count
      |> Enum.find_value(fn longer_count ->
        longer_list = Map.get(results, longer_count)
        longer_prefix = Enum.take(longer_list, current_length)

        if current_list != longer_prefix do
          "Inconsistency between replica_count=#{current} and replica_count=#{longer_count}: " <>
            "shorter list #{inspect(current_list)} is not a prefix of longer list #{inspect(longer_list)}"
        end
      end)

    inconsistency || find_inconsistency(results, current + 1, max_count)
  end
end
