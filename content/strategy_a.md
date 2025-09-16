# Strategy A: Distributed Data Replication Algorithm

## Overview

Strategy A is a deterministic replication algorithm designed for distributed systems with hierarchical failure domains. It balances **fast local failover** with **maximum disaster recovery** by strategically placing replicas across regions and availability zones.

## Problem Context

### System Architecture
- **Regions**: Geographic data center locations (e.g., Amsterdam, Dublin, Tokyo)
- **Availability Zones (AZs)**: Isolated failure domains within a region (e.g., AZ1, AZ2, AZ3)  
- **Virtual Machines (VMs)**: Individual compute nodes within an AZ
- **Compute Node**: Uniquely identified by `{region, zone, vm_id}` tuple

### Input
- **Rendezvous-hashed node list**: Pre-sorted list of compute nodes for a specific data item
- **Replica count (n)**: Number of replicas to create (n ≥ 2)
- **Primary**: First node in the list stores the master copy

### Failure Scenarios
1. **VM failure**: Individual node goes down
2. **AZ failure**: Entire availability zone becomes unavailable  
3. **Regional failure**: Entire geographic region becomes unreachable

## Algorithm Goals

1. **Fast AZ Failover**: Enable quick promotion when primary's AZ fails
2. **Regional Disaster Recovery**: Survive complete regional outages
3. **AZ Diversity**: Avoid concentration in same availability zones
4. **Deterministic**: Same input always produces same output
5. **Consistent**: Shorter replica lists are prefixes of longer ones

## Strategy A Algorithm

### Core Principle
**Same-region replica first, then maximize geographic diversity**

### Step-by-Step Process

#### Step 1: Select Primary
```
primary = first_node_in_rendezvous_list
```

#### Step 2: Find Same-Region Replica (Fast Failover)
```
same_region_replica = find_first_node_where:
  - node.region == primary.region
  - node.zone != primary.zone
```

**Purpose**: Enables fast failover when primary's AZ fails, while keeping data in the same region for low latency.

#### Step 3: Fill Remaining Replicas (Multi-Pass Selection)

The algorithm uses a **three-pass approach** to maximize resilience:

##### Pass 1: Regional Diversity (Disaster Recovery)
```
For each remaining replica slot:
  Select first unused node where:
    - node.region NOT in used_regions
    - node NOT already selected
  
  Mark node.region as used
```

**Purpose**: Spreads replicas across different geographic regions for maximum disaster recovery.

##### Pass 2: AZ Diversity (Fault Isolation)  
```
If still need more replicas:
  For each remaining replica slot:
    Select first unused node where:
      - {node.region, node.zone} NOT in used_azs
      - node NOT already selected
```

**Purpose**: After exhausting unused regions, maximize availability zone diversity.

##### Pass 3: Fallback (Deterministic Completion)
```
If still need more replicas:
  For each remaining replica slot:
    Select first unused node in rendezvous order
```

**Purpose**: Ensures algorithm always completes deterministically, even with limited node diversity.

## Example Walkthrough

### Input
```
Rendezvous-hashed list:
1. {Amsterdam, AZ2, VM3} ← PRIMARY
2. {Dublin, AZ3, VM1}
3. {Amsterdam, AZ2, VM1}     ← Same region+AZ as primary (skip)
4. {Dublin, AZ2, VM2}
5. {Tokyo, AZ1, VM4}
6. {Chicago, AZ3, VM2}  
7. {Amsterdam, AZ1, VM4}     ← Same region, different AZ
8. {Singapore, AZ2, VM1}

Request: 4 replicas (5 total copies)
```

### Execution

#### Step 1: Primary Selection
```
Primary: {Amsterdam, AZ2, VM3}
used_regions = {Amsterdam}
```

#### Step 2: Same-Region Replica
```
Scan list for Amsterdam + different AZ:
- Skip positions 2,4,5,6,8 (wrong region)
- Skip position 3 (same region+AZ)  
- ✅ Select position 7: {Amsterdam, AZ1, VM4}

used_nodes = [primary, same_region_replica]
remaining_needed = 3
```

#### Step 3: Pass 1 - Regional Diversity
```
used_regions = {Amsterdam}

Position 2: Dublin ∉ used_regions → ✅ Select {Dublin, AZ3, VM1}
used_regions = {Amsterdam, Dublin}

Position 5: Tokyo ∉ used_regions → ✅ Select {Tokyo, AZ1, VM4}  
used_regions = {Amsterdam, Dublin, Tokyo}

Position 6: Chicago ∉ used_regions → ✅ Select {Chicago, AZ3, VM2}
used_regions = {Amsterdam, Dublin, Tokyo, Chicago}

remaining_needed = 0 (done!)
```

### Final Result
```
1. {Amsterdam, AZ2, VM3} ← Primary
2. {Amsterdam, AZ1, VM4} ← Same-region replica (fast failover)
3. {Dublin, AZ3, VM1}    ← Regional diversity  
4. {Tokyo, AZ1, VM4}     ← Regional diversity
5. {Chicago, AZ3, VM2}   ← Regional diversity
```

## Edge Cases

### Insufficient Same-Region AZs
If no same-region, different-AZ replica exists:
- Algorithm continues with regional diversity
- Still creates requested number of replicas
- Documents the limitation in logs/metrics

### More Replicas Than Regions
When `n > available_regions`:
- Fills all regions first (Pass 1)
- Uses AZ diversity within regions (Pass 2)  
- Falls back to multiple replicas per AZ if needed (Pass 3)

### Limited Node Diversity
Algorithm gracefully degrades:
- Uses all available unique AZs before reusing
- Maintains deterministic ordering via rendezvous hash
- Never fails to complete (always returns requested count)

## Consistency Property

**Critical Invariant**: Shorter replica lists are always prefixes of longer lists.

```
select_replicas(nodes, 3) = [A, B, C, D]
select_replicas(nodes, 5) = [A, B, C, D, E, F]
                            ^^^^^^^^^ 
                            same prefix
```

This enables:
- **Dynamic scaling**: Can increase replica count without disrupting existing placements
- **Rolling upgrades**: Predictable replica ordering across configuration changes
- **Debugging**: Easier to reason about placement decisions

## Implementation Notes

### Data Structures
- **used_regions**: Set of region names already containing replicas
- **used_azs**: Set of `{region, zone}` tuples already containing replicas  
- **used_nodes**: List of nodes already selected (prevents duplicates)

### Performance Characteristics
- **Time Complexity**: O(n × m) where n = replica_count, m = node_list_length
- **Space Complexity**: O(n) for tracking used nodes/regions/AZs
- **Deterministic**: Same inputs always produce identical outputs

### Language-Agnostic Implementation Tips

1. **Maintain rendezvous order**: Always scan the pre-sorted list from beginning to end
2. **Track state carefully**: Update used_regions/used_azs as you select nodes
3. **Multi-pass structure**: Implement three distinct selection phases
4. **Prefix consistency**: Ensure earlier selections don't change when extending replica count
5. **Graceful degradation**: Handle edge cases without failing

## Testing Strategy

### Unit Tests
- Small fixed node lists with known expected outputs
- Edge cases (insufficient regions, AZs, etc.)
- Consistency validation across different replica counts

### Property Tests  
- Verify all selected nodes are unique
- Confirm same-region replica has different AZ than primary
- Validate regional diversity maximization
- Check AZ diversity after regional exhaustion

### Integration Tests
- Large realistic node topologies
- Performance under various replica count scenarios
- Consistency validation across replica count ranges
