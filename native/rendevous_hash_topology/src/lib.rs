use rustler::NifStruct;
use std::collections::{HashMap, HashSet};

#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, NifStruct)]
#[module = "RendevousHashTopology.ComputeNode"]
pub struct ComputeNode {
    pub region: String,
    pub zone: String,
    pub id: String,
}

pub struct DataReplicationImpl;

impl DataReplicationImpl {
    pub fn sort_by_optimum_storage_resiliency(
        nodes: &[ComputeNode],
        replica_count: usize,
    ) -> Vec<ComputeNode> {
        if nodes.is_empty() || replica_count == 0 {
            return nodes.iter().take(1).cloned().collect();
        }

        let mut selected_indices = Vec::with_capacity(replica_count + 1);
        let mut used_regions = HashSet::new();
        let mut used_azs = HashSet::new();
        let mut used_node_indices = HashSet::new();

        // Step 1: Select Primary
        let primary = &nodes[0];
        selected_indices.push(0);
        used_regions.insert(primary.region.clone());
        used_azs.insert((primary.region.clone(), primary.zone.clone()));
        used_node_indices.insert(0);

        let mut remaining_needed = replica_count;

        // Step 2: Find Same-Region Replica (Fast Failover)
        let same_region_replica_idx =
            Self::find_same_region_replica(nodes, primary, &used_node_indices).or_else(|| {
                Self::find_fallback_same_region_replica(nodes, primary, &used_node_indices)
            });

        if let Some(replica_idx) = same_region_replica_idx {
            let same_region_replica = &nodes[replica_idx];
            selected_indices.push(replica_idx);
            used_azs.insert((
                same_region_replica.region.clone(),
                same_region_replica.zone.clone(),
            ));
            used_node_indices.insert(replica_idx);
            remaining_needed -= 1;
        }

        // Step 3: Fill Remaining Replicas (Multi-Pass Selection)
        if remaining_needed > 0 {
            remaining_needed = Self::pass_1_regional_diversity(
                nodes,
                &mut selected_indices,
                &mut used_regions,
                &mut used_azs,
                &mut used_node_indices,
                remaining_needed,
            );
        }

        if remaining_needed > 0 {
            remaining_needed = Self::pass_2_unused_az_selection(
                nodes,
                &mut selected_indices,
                &mut used_azs,
                &mut used_node_indices,
                remaining_needed,
            );
        }

        if remaining_needed > 0 {
            Self::pass_3_balanced_selection(
                nodes,
                &mut selected_indices,
                &used_node_indices,
                remaining_needed,
            );
        }

        // Only clone the nodes that were actually selected
        selected_indices
            .into_iter()
            .map(|idx| nodes[idx].clone())
            .collect()
    }

    /// Find fallback same-region replica (any zone) when different-zone not available
    #[inline]
    fn find_fallback_same_region_replica(
        nodes: &[ComputeNode],
        primary: &ComputeNode,
        used_node_indices: &HashSet<usize>,
    ) -> Option<usize> {
        nodes.iter().enumerate().find_map(|(idx, node)| {
            if !used_node_indices.contains(&idx) && node.region == primary.region {
                Some(idx)
            } else {
                None
            }
        })
    }

    /// Find the first same-region, different-AZ node for fast failover
    #[inline]
    fn find_same_region_replica(
        nodes: &[ComputeNode],
        primary: &ComputeNode,
        used_node_indices: &HashSet<usize>,
    ) -> Option<usize> {
        nodes.iter().enumerate().find_map(|(idx, node)| {
            if !used_node_indices.contains(&idx)
                && node.region == primary.region
                && node.zone != primary.zone
            {
                Some(idx)
            } else {
                None
            }
        })
    }

    /// Pass 1: Regional Diversity (Disaster Recovery)
    fn pass_1_regional_diversity(
        nodes: &[ComputeNode],
        selected_indices: &mut Vec<usize>,
        used_regions: &mut HashSet<String>,
        used_azs: &mut HashSet<(String, String)>,
        used_node_indices: &mut HashSet<usize>,
        mut remaining_needed: usize,
    ) -> usize {
        for (idx, node) in nodes.iter().enumerate() {
            if remaining_needed == 0 {
                break;
            }

            if used_node_indices.contains(&idx) {
                continue;
            }

            if !used_regions.contains(&node.region) {
                selected_indices.push(idx);
                used_regions.insert(node.region.clone());
                used_azs.insert((node.region.clone(), node.zone.clone()));
                used_node_indices.insert(idx);
                remaining_needed -= 1;
            }
        }
        remaining_needed
    }

    /// Pass 2: Simple Unused AZ Selection (matches updated Elixir implementation)
    fn pass_2_unused_az_selection(
        nodes: &[ComputeNode],
        selected_indices: &mut Vec<usize>,
        used_azs: &mut HashSet<(String, String)>,
        used_node_indices: &mut HashSet<usize>,
        mut remaining_needed: usize,
    ) -> usize {
        for (idx, node) in nodes.iter().enumerate() {
            if remaining_needed == 0 {
                break;
            }

            if used_node_indices.contains(&idx) {
                continue;
            }

            let node_az = (node.region.clone(), node.zone.clone());
            if !used_azs.contains(&node_az) {
                selected_indices.push(idx);
                used_azs.insert(node_az);
                used_node_indices.insert(idx);
                remaining_needed -= 1;
            }
        }
        remaining_needed
    }

    /// Pass 3: Balanced Round-Robin Selection (matches Elixir balanced algorithm)
    fn pass_3_balanced_selection(
        nodes: &[ComputeNode],
        selected_indices: &mut Vec<usize>,
        used_node_indices: &HashSet<usize>,
        mut remaining_needed: usize,
    ) {
        // Get available node indices
        let mut available_indices: Vec<usize> = (0..nodes.len())
            .filter(|idx| !used_node_indices.contains(idx))
            .collect();

        // Build previously selected nodes list
        let _previously_selected: Vec<&ComputeNode> =
            selected_indices.iter().map(|&idx| &nodes[idx]).collect();

        // Perform balanced selection
        while remaining_needed > 0 && !available_indices.is_empty() {
            // Calculate current distribution including all selected nodes
            let all_selected: Vec<&ComputeNode> =
                selected_indices.iter().map(|&idx| &nodes[idx]).collect();

            let region_counts = Self::count_by_region(&all_selected);
            let az_counts = Self::count_by_az(&all_selected);

            let min_region_count = Self::get_min_count(&region_counts);
            let min_az_count = Self::get_min_count(&az_counts);

            // Find best balanced node from available indices
            let best_idx = Self::find_best_balanced_node(
                nodes,
                &available_indices,
                &region_counts,
                &az_counts,
                min_region_count,
                min_az_count,
            );

            // Add selected node and remove from available
            selected_indices.push(best_idx);
            available_indices.retain(|&idx| idx != best_idx);
            remaining_needed -= 1;
        }
    }

    /// Find the first available node (in input order) that provides best balance
    fn find_best_balanced_node(
        nodes: &[ComputeNode],
        available_indices: &[usize],
        region_counts: &HashMap<String, usize>,
        az_counts: &HashMap<(String, String), usize>,
        min_region_count: usize,
        min_az_count: usize,
    ) -> usize {
        // Priority 1: Find node in least-used region
        for &idx in available_indices {
            let node = &nodes[idx];
            let region_count = region_counts.get(&node.region).unwrap_or(&0);
            if *region_count == min_region_count {
                return idx;
            }
        }

        // Priority 2: Find node in least-used AZ
        for &idx in available_indices {
            let node = &nodes[idx];
            let az_key = (node.region.clone(), node.zone.clone());
            let az_count = az_counts.get(&az_key).unwrap_or(&0);
            if *az_count == min_az_count {
                return idx;
            }
        }

        // Fallback: return first available (should not happen with correct logic)
        available_indices[0]
    }

    /// Count nodes by region
    fn count_by_region(nodes: &[&ComputeNode]) -> HashMap<String, usize> {
        let mut counts = HashMap::new();
        for node in nodes {
            *counts.entry(node.region.clone()).or_insert(0) += 1;
        }
        counts
    }

    /// Count nodes by AZ (region + zone combination)
    fn count_by_az(nodes: &[&ComputeNode]) -> HashMap<(String, String), usize> {
        let mut counts = HashMap::new();
        for node in nodes {
            let az_key = (node.region.clone(), node.zone.clone());
            *counts.entry(az_key).or_insert(0) += 1;
        }
        counts
    }

    /// Get minimum count from a count map (0 if empty)
    fn get_min_count(count_map: &HashMap<impl Clone, usize>) -> usize {
        if count_map.is_empty() {
            0
        } else {
            *count_map.values().min().unwrap_or(&0)
        }
    }
}

#[rustler::nif]
pub fn sort_by_optimum_storage_resiliency(
    elixir_nodes: Vec<ComputeNode>,
    replica_count: usize,
) -> Vec<ComputeNode> {
    DataReplicationImpl::sort_by_optimum_storage_resiliency(&elixir_nodes, replica_count)
}

rustler::init!("Elixir.RendevousHashTopology.Native");
