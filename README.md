# RendevousHashTopology

A topology-aware rendezvous hashing implementation for distributed systems in Elixir. This library provides intelligent replica selection algorithms that optimize storage resiliency by considering geographical distribution across regions and availability zones.

## Features

- **Topology-Aware Replica Selection**: Prioritizes geographical diversity across regions and availability zones for optimal disaster recovery
- **Consistent Hashing**: Maintains consistency when replica counts change - shorter replica lists are always prefixes of longer ones
- **Multi-Implementation Support**: Includes both pure Elixir and Rust/Native implementations for performance flexibility
- **ComputeNode Modeling**: Represents distributed system nodes with region, zone, and unique identifier structure
- **Distribution Analysis**: Built-in tools for validating replication consistency and analyzing node distribution patterns

## Core Algorithm

The replica selection algorithm follows a three-pass approach:

1. **Regional Diversity**: Selects replicas from different regions first to maximize disaster recovery capabilities
2. **Availability Zone Diversity**: Within regions, prioritizes different availability zones for fault tolerance
3. **Balanced Selection**: Uses round-robin balancing for remaining replica selections to ensure even distribution

## Usage

The primary API provides rendezvous-hash based replica selection optimized for storage resiliency:

## Installation

If [available in Hex](https://hex.pm/docs/publish), the package can be installed
by adding `rendevous_hash_topology` to your list of dependencies in `mix.exs`. 

Until then, you need to pull from GitHub like this:

```elixir
def deps do
  [
    {:rendevous_hash_topology, github: "chgeuer/rendevous_hash_topology"}
  ]
end
```


## Links

- https://en.wikipedia.org/wiki/Rendezvous_hashing
- https://www.npiontko.pro/2024/12/23/computation-efficient-rendezvous-hashing
