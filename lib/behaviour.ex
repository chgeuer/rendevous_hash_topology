defmodule RendevousHashTopology.Behaviour do
  @moduledoc """
  A behaviour for sorting nodes by optimal storage resiliency.
  """

  @type stringable :: String.Chars.t()
  @type node_list :: [stringable()]
  @type replica_count :: non_neg_integer()

  @callback sort_by_optimum_storage_resiliency(
              node_list :: node_list(),
              replica_count :: replica_count
            ) :: node_list()
end
