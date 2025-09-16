defmodule RendevousHashTopology do
  @moduledoc """
  Documentation for `RendevousHashTopology`.
  """

  @behaviour RendevousHashTopology.Behaviour

  def sort_by_optimum_storage_resiliency(list),
    do: sort_by_optimum_storage_resiliency(list, length(list))

  @impl RendevousHashTopology.Behaviour
  def sort_by_optimum_storage_resiliency(params, replica_count),
    do: RendevousHashTopology.Native.sort_by_optimum_storage_resiliency(params, replica_count)

  def get_leader(bucket_hashes, key) do
    bucket_hashes
    |> RendevousHash.list(key)
    |> hd
  end
end
