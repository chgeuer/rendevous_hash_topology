defmodule RendevousHashTopology.Native do
  @moduledoc """
  Native Rust implementation of rendezvous hashing using NIFs.

  Provides high-performance hashing operations through Rustler bindings.
  """
  use Rustler, otp_app: :rendevous_hash_topology, crate: "rendevous_hash_topology"
  @behaviour RendevousHashTopology.Behaviour

  def sort_by_optimum_storage_resiliency(list),
    do: __MODULE__.sort_by_optimum_storage_resiliency(list, length(list))

  @impl RendevousHashTopology.Behaviour
  def sort_by_optimum_storage_resiliency(_nodes, _replica_count),
    do: :erlang.nif_error(:nif_not_loaded)
end
