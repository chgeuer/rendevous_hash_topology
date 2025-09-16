defmodule RendevousHashTopology.Helpers.Drawing do
  @moduledoc """
  Advanced SVG generation for visualizing distributed system node layouts.

  Generates grid-based visualizations of compute nodes organized by regions
  and availability zones, with support for replica arrows and highlighting.
  """

  @node_width 32
  @node_height 20
  @node_spacing 8
  @zone_padding 10
  @region_padding 20
  @canvas_padding 20
  @zone_header_height 20
  @region_header_height 25

  @primary_color "#ff4444"
  @main_replica "#4444ff"
  @less_critical_replica "#bbbbff"
  @unused_node "#999999"

  @doc """
  Generates an SVG visualization of a replication strategy.

  ## Parameters
  - `nodes`: List of ComputeNode structs, where the first is the primary
  - `replica_count`: Number of replicas to create from the rest of the list

  ## Returns
  A string containing the SVG markup
  """
  def generate_svg([primary | rest], replica_count) do
    # Determine node roles
    replicas = Enum.take(rest, replica_count)
    unused = Enum.drop(rest, replica_count)

    # Organize all nodes by region and zone
    all_nodes = [primary | rest]
    organized = organize_nodes(all_nodes)

    region_count = Map.keys(organized) |> length()

    # Create color mapping for each node
    node_colors = create_node_color_map(primary, replicas, unused, region_count)

    # Calculate complete layout with positions
    layout = calculate_complete_layout(organized, node_colors)

    """
    <svg xmlns="http://www.w3.org/2000/svg"
         width="#{layout.canvas_width}"
         height="#{layout.canvas_height}"
         viewBox="0 0 #{layout.canvas_width} #{layout.canvas_height}">
      #{generate_svg_structure(layout.regions)}
      #{generate_replica_arrows(primary, replicas, layout, organized)}
    </svg>
    """
  end

  # Organize nodes into a nested map: region -> zone -> [nodes]
  defp organize_nodes(nodes) do
    nodes
    |> Enum.group_by(& &1.region)
    |> Enum.map(fn {region, region_nodes} ->
      zones =
        region_nodes
        |> Enum.group_by(& &1.zone)
        |> Enum.map(fn {zone, zone_nodes} ->
          sorted_nodes = Enum.sort_by(zone_nodes, & &1.id)
          {zone, sorted_nodes}
        end)
        |> Enum.sort_by(&elem(&1, 0))
        |> Map.new()

      {region, zones}
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Map.new()
  end

  # Create a map of node -> color for easy lookup
  defp create_node_color_map(primary, replicas, unused, region_count) do
    primary_map = %{
      node_key(primary) => @primary_color
    }

    main_replica_map =
      replicas
      |> Enum.take(region_count)
      |> Enum.map(&{node_key(&1), @main_replica})
      |> Map.new()

    less_critical_replica_map =
      replicas
      |> Enum.drop(region_count)
      |> Enum.map(&{node_key(&1), @less_critical_replica})
      |> Map.new()

    unused_map =
      unused
      |> Enum.map(&{node_key(&1), @unused_node})
      |> Map.new()

    # Map.merge(primary_map, Map.merge(replica_map, unused_map))
    primary_map
    |> Map.merge(main_replica_map)
    |> Map.merge(less_critical_replica_map)
    |> Map.merge(unused_map)
  end

  # Create a unique key for a node
  defp node_key(node), do: to_string(node)

  # Calculate complete layout with all positions
  defp calculate_complete_layout(organized, node_colors) do
    regions = Map.keys(organized) |> Enum.sort()

    # Calculate region grid layout
    {region_rows, region_cols} = calculate_grid_layout(length(regions), :region)

    # First pass: calculate dimensions for all regions
    region_dimensions =
      regions
      |> Enum.map(fn region_name ->
        zones = Map.get(organized, region_name, %{})
        {region_name, calculate_region_size(zones)}
      end)
      |> Map.new()

    # Calculate canvas size based on grid layout
    {canvas_width, canvas_height} =
      calculate_canvas_size(
        region_dimensions,
        regions,
        region_rows,
        region_cols
      )

    # Second pass: position regions and their contents
    positioned_regions =
      regions
      |> Enum.with_index()
      |> Enum.map(fn {region_name, index} ->
        row = div(index, region_cols)
        col = rem(index, region_cols)

        # Calculate region position
        {region_x, region_y} =
          calculate_region_position(
            region_dimensions,
            regions,
            row,
            col,
            region_cols
          )

        # Get region dimensions
        {region_width, region_height} = Map.get(region_dimensions, region_name)

        # Position zones within region
        zones = Map.get(organized, region_name, %{})
        positioned_zones = position_zones_in_region(zones, region_x, region_y, node_colors)

        %{
          name: region_name,
          x: region_x,
          y: region_y,
          width: region_width,
          height: region_height,
          zones: positioned_zones
        }
      end)

    # Collect all node positions for arrow drawing
    node_positions = collect_node_positions(positioned_regions)

    %{
      canvas_width: canvas_width,
      canvas_height: canvas_height,
      regions: positioned_regions,
      node_positions: node_positions
    }
  end

  # Calculate the size of a region based on its zones
  defp calculate_region_size(zones) when zones == %{} do
    # Minimum region size for empty regions
    {120, 80}
  end

  defp calculate_region_size(zones) do
    zone_count = map_size(zones)
    {zone_rows, zone_cols} = calculate_grid_layout(zone_count, :zone)

    # Calculate max zone dimensions
    max_nodes_in_zone =
      zones
      |> Map.values()
      |> Enum.map(&length/1)
      |> Enum.max(fn -> 0 end)

    # Calculate zone dimensions
    {node_rows, node_cols} = calculate_grid_layout(max_nodes_in_zone, :node)
    zone_width = node_cols * @node_width + (node_cols + 1) * @node_spacing
    zone_height = @zone_header_height + node_rows * @node_height + (node_rows + 1) * @node_spacing

    # Calculate region dimensions
    region_width = zone_cols * zone_width + (zone_cols + 1) * @zone_padding

    region_height =
      @region_header_height + zone_rows * zone_height + (zone_rows + 1) * @zone_padding

    {region_width, region_height}
  end

  # Calculate total canvas size
  defp calculate_canvas_size(region_dimensions, regions, rows, cols) do
    # Calculate max width for each column
    col_widths =
      0..(cols - 1)
      |> Enum.map(fn col ->
        regions
        |> Enum.with_index()
        |> Enum.filter(fn {_, idx} -> rem(idx, cols) == col end)
        |> Enum.map(fn {region, _} ->
          elem(Map.get(region_dimensions, region, {0, 0}), 0)
        end)
        |> Enum.max(fn -> 0 end)
      end)

    # Calculate max height for each row
    row_heights =
      0..(rows - 1)
      |> Enum.map(fn row ->
        regions
        |> Enum.with_index()
        |> Enum.filter(fn {_, idx} -> div(idx, cols) == row end)
        |> Enum.map(fn {region, _} ->
          elem(Map.get(region_dimensions, region, {0, 0}), 1)
        end)
        |> Enum.max(fn -> 0 end)
      end)

    total_width = Enum.sum(col_widths) + (cols + 1) * @region_padding + 2 * @canvas_padding
    total_height = Enum.sum(row_heights) + (rows + 1) * @region_padding + 2 * @canvas_padding

    {total_width, total_height}
  end

  # Calculate the position of a region in the grid
  defp calculate_region_position(region_dimensions, regions, row, col, region_cols) do
    # Calculate x offset from previous columns
    x_offset =
      regions
      |> Enum.with_index()
      |> Enum.filter(fn {_, idx} ->
        div(idx, region_cols) == row && rem(idx, region_cols) < col
      end)
      |> Enum.map(fn {region, _} ->
        elem(Map.get(region_dimensions, region, {0, 0}), 0)
      end)
      |> Enum.sum()

    # Calculate y offset from previous rows
    y_offset =
      regions
      |> Enum.with_index()
      |> Enum.filter(fn {_, idx} -> div(idx, region_cols) < row end)
      |> Enum.group_by(fn {_, idx} -> div(idx, region_cols) end)
      |> Enum.map(fn {_, group} ->
        group
        |> Enum.map(fn {region, _} ->
          elem(Map.get(region_dimensions, region, {0, 0}), 1)
        end)
        |> Enum.max(fn -> 0 end)
      end)
      |> Enum.sum()

    x = @canvas_padding + @region_padding + x_offset + col * @region_padding
    y = @canvas_padding + @region_padding + y_offset + row * @region_padding

    {x, y}
  end

  # Position zones within a region
  defp position_zones_in_region(zones, region_x, region_y, node_colors) do
    zone_list = zones |> Map.to_list() |> Enum.sort_by(&elem(&1, 0))
    zone_count = length(zone_list)

    {_zone_rows, zone_cols} = calculate_grid_layout(zone_count, :zone)

    zone_list
    |> Enum.with_index()
    |> Enum.map(fn {{zone_name, nodes}, index} ->
      row = div(index, zone_cols)
      col = rem(index, zone_cols)

      # Calculate zone dimensions
      node_count = length(nodes)
      {node_rows, node_cols} = calculate_grid_layout(node_count, :node)

      zone_width =
        if node_count > 0 do
          node_cols * @node_width + (node_cols + 1) * @node_spacing
        else
          80
        end

      zone_height =
        if node_count > 0 do
          @zone_header_height + node_rows * @node_height + (node_rows + 1) * @node_spacing
        else
          60
        end

      # Calculate zone position within region
      zone_x = region_x + @zone_padding + col * (zone_width + @zone_padding)

      zone_y =
        region_y + @region_header_height + @zone_padding + row * (zone_height + @zone_padding)

      # Position nodes within zone
      positioned_nodes =
        nodes
        |> Enum.with_index()
        |> Enum.map(fn {node, n_index} ->
          n_row = div(n_index, node_cols)
          n_col = rem(n_index, node_cols)

          node_x =
            zone_x + @node_spacing + n_col * (@node_width + @node_spacing) + @node_width / 2

          node_y =
            zone_y + @zone_header_height + @node_spacing + n_row * (@node_height + @node_spacing) +
              @node_height / 2

          %{
            node: node,
            x: node_x,
            y: node_y,
            color: Map.get(node_colors, node_key(node), "#999999")
          }
        end)

      %{
        name: zone_name,
        x: zone_x,
        y: zone_y,
        width: zone_width,
        height: zone_height,
        nodes: positioned_nodes
      }
    end)
  end

  # Collect all node positions for arrow drawing
  defp collect_node_positions(regions) do
    regions
    |> Enum.flat_map(&extract_zone_node_positions/1)
    |> Map.new()
  end

  # Extract node positions from all zones in a region
  defp extract_zone_node_positions(region) do
    Enum.flat_map(region.zones, fn zone ->
      Enum.map(zone.nodes, fn node_info ->
        {node_key(node_info.node), {node_info.x, node_info.y}}
      end)
    end)
  end

  # Calculate optimal grid layout based on count and type
  defp calculate_grid_layout(count, type) do
    case {type, count} do
      {_, 0} -> {1, 1}
      {_, 1} -> {1, 1}
      {:region, n} -> calculate_region_grid_layout(n)
      {:zone, n} -> calculate_zone_grid_layout(n)
      {:node, n} -> calculate_node_grid_layout(n)
      {_, n} -> calculate_square_grid_layout(n)
    end
  end

  # Region layouts - prefer vertical for small counts
  defp calculate_region_grid_layout(n) when n <= 2, do: {n, 1}
  defp calculate_region_grid_layout(3), do: {1, 3}
  defp calculate_region_grid_layout(4), do: {2, 2}
  defp calculate_region_grid_layout(n) when n <= 6, do: {3, 2}
  defp calculate_region_grid_layout(n) when n <= 9, do: {3, 3}
  defp calculate_region_grid_layout(n) when n <= 12, do: {4, 3}
  defp calculate_region_grid_layout(n), do: calculate_square_grid_layout(n)

  # Zone layouts - prefer vertical for small counts
  defp calculate_zone_grid_layout(n) when n <= 4, do: {n, 1}
  defp calculate_zone_grid_layout(n) when n <= 6, do: {3, 2}
  defp calculate_zone_grid_layout(n) when n <= 9, do: {3, 3}
  defp calculate_zone_grid_layout(n), do: calculate_square_grid_layout(n)

  # Node layouts - prefer horizontal for small counts
  defp calculate_node_grid_layout(n) when n <= 4, do: {1, n}
  defp calculate_node_grid_layout(n) when n <= 8, do: {2, 4}
  defp calculate_node_grid_layout(n) when n <= 12, do: {3, 4}
  defp calculate_node_grid_layout(n), do: calculate_square_grid_layout(n)

  # Default: make it as square as possible
  defp calculate_square_grid_layout(n) do
    cols = :math.ceil(:math.sqrt(n)) |> round()
    rows = :math.ceil(n / cols) |> round()
    {rows, cols}
  end

  # Generate the SVG structure
  defp generate_svg_structure(regions) do
    """
    #{generate_styles()}
    #{generate_regions_svg(regions)}
    """
  end

  # Generate CSS styles
  defp generate_styles do
    """
    <style>
      .region { fill: #f5f5f5; stroke: #000000; stroke-width: 2; }
      .zone { fill: #ffffff; stroke: #999999; stroke-width: 1; }
      .node { stroke-width: 1; }
      .node-text { fill: white; font-size: 10px; font-family: Arial, sans-serif; text-anchor: middle; }
      .region-title { font-size: 14px; font-weight: bold; font-family: Arial, sans-serif; }
      .zone-title { font-size: 11px; font-family: Arial, sans-serif; fill: #666666; }
      .arrow-thick { stroke: #ff4444; stroke-width: 3; opacity: 1.0; fill: none; }
      .arrow-medium { stroke: #ff4444; stroke-width: 2; opacity: 0.8; fill: none; }
      .arrow-thin { stroke: #ff4444; stroke-width: 1; opacity: 0.5; stroke-dasharray: 4,2; fill: none; }
      .arrowhead-thick { fill: #ff4444; opacity: 1.0; }
      .arrowhead-medium { fill: #ff4444; opacity: 0.8; }
      .arrowhead-thin { fill: #ff4444; opacity: 0.5; }
    </style>
    """
  end

  # Generate SVG for all regions
  defp generate_regions_svg(regions) do
    Enum.map_join(regions, "\n", &generate_region_svg/1)
  end

  # Generate SVG for a single region
  defp generate_region_svg(region) do
    """
    <g>
      <rect x="#{region.x}"      y="#{region.y}" width="#{region.width}" height="#{region.height}" class="region" rx="10" ry="10"/>
      <text x="#{region.x + 10}" y="#{region.y + 18}" class="region-title">#{region.name}</text>
      #{generate_zones_svg(region.zones)}
    </g>
    """
  end

  # Generate SVG for all zones
  defp generate_zones_svg(zones) do
    Enum.map_join(zones, "\n", &generate_zone_svg/1)
  end

  # Generate SVG for a single zone
  defp generate_zone_svg(zone) do
    """
    <g>
      <rect x="#{zone.x}" y="#{zone.y}" width="#{zone.width}" height="#{zone.height}"
            class="zone" rx="5" ry="5"/>
      <text x="#{zone.x + 5}" y="#{zone.y + 13}" class="zone-title">#{zone.name}</text>
      #{generate_nodes_svg(zone.nodes)}
    </g>
    """
  end

  # Generate SVG for all nodes
  defp generate_nodes_svg(nodes) do
    Enum.map_join(nodes, "\n", &generate_node_svg/1)
  end

  # Generate SVG for a single node
  defp generate_node_svg(node_info) do
    # Node position is center, adjust to top-left for rectangle
    x = node_info.x - @node_width / 2
    y = node_info.y - @node_height / 2

    stroke_color =
      case node_info.color do
        "#ff4444" -> "#cc0000"
        "#4444ff" -> "#0000cc"
        _ -> "#666666"
      end

    """
    <g>
      <rect x="#{x}" y="#{y}" width="#{@node_width}" height="#{@node_height}"
            class="node" fill="#{node_info.color}" stroke="#{stroke_color}" rx="4" ry="4"/>
      <text x="#{node_info.x}" y="#{node_info.y + 3}" class="node-text">#{node_info.node.id}</text>
    </g>
    """
  end

  # Generate arrows from primary to replicas
  defp generate_replica_arrows(primary, replicas, layout, organized) do
    primary_pos = Map.get(layout.node_positions, node_key(primary))

    if primary_pos == nil do
      ""
    else
      regions = Map.keys(organized) |> length()

      # Track connected regions and zones for priority
      {arrows, _} =
        replicas
        |> Enum.with_index()
        |> Enum.map_reduce({MapSet.new(), MapSet.new()}, fn {replica, index}, acc ->
          process_replica_arrow_with_head(replica, index, primary_pos, layout, regions, acc)
        end)

      arrows |> Enum.join("\n")
    end
  end

  # Process a single replica arrow with head, handling positioning and styling
  defp process_replica_arrow_with_head(
         replica,
         index,
         primary_pos,
         layout,
         regions,
         {connected_regions, connected_zones}
       ) do
    replica_pos = Map.get(layout.node_positions, node_key(replica))

    if replica_pos == nil do
      {"", {connected_regions, connected_zones}}
    else
      # Determine arrow style based on priority
      {arrow_class, new_regions, new_zones} =
        determine_arrow_priority(
          replica,
          index,
          regions,
          connected_regions,
          connected_zones
        )

      arrow_svg = draw_arrow_with_head(primary_pos, replica_pos, arrow_class)

      {arrow_svg, {new_regions, new_zones}}
    end
  end

  # Determine arrow priority and style
  defp determine_arrow_priority(replica, _index, region_count, connected_regions, connected_zones) do
    zone_key = {replica.region, replica.zone}

    cond do
      # First connections to each region (thick arrows)
      not MapSet.member?(connected_regions, replica.region) and
          MapSet.size(connected_regions) < region_count ->
        {"arrow-thick", MapSet.put(connected_regions, replica.region),
         MapSet.put(connected_zones, zone_key)}

      # Connections to new zones (medium arrows)
      not MapSet.member?(connected_zones, zone_key) ->
        {"arrow-medium", connected_regions, MapSet.put(connected_zones, zone_key)}

      # Additional redundancy (thin arrows)
      true ->
        {"arrow-thin", connected_regions, connected_zones}
    end
  end

  # Draw arrow with proper intersection calculation
  defp draw_arrow_with_head({x1, y1}, {x2, y2}, arrow_class) do
    # Calculate angle from source to target
    dx = x2 - x1
    dy = y2 - y1
    angle = :math.atan2(dy, dx)

    # Calculate border intersection points
    {start_x, start_y} = calculate_rect_border_point(x1, y1, angle, @node_width, @node_height)

    {end_x, end_y} =
      calculate_rect_border_point(x2, y2, angle + :math.pi(), @node_width, @node_height)

    # Create arrow head
    arrowhead_class = String.replace(arrow_class, "arrow-", "arrowhead-")
    arrowhead = create_arrowhead(end_x, end_y, angle, arrowhead_class)

    """
    <g>
      <line x1="#{start_x}" y1="#{start_y}" x2="#{end_x}" y2="#{end_y}" class="#{arrow_class}"/>
      #{arrowhead}
    </g>
    """
  end

  # Calculate where line intersects rectangle border
  defp calculate_rect_border_point(cx, cy, angle, width, height) do
    # Rectangle half-dimensions
    hw = width / 2
    hh = height / 2

    # Direction components
    cos_a = :math.cos(angle)
    sin_a = :math.sin(angle)

    # Calculate intersection with rectangle edges
    # We need the point where the ray from center intersects the rectangle

    # Check which edge we'll hit first
    t_x = if cos_a != 0, do: hw / abs(cos_a), else: 999_999
    t_y = if sin_a != 0, do: hh / abs(sin_a), else: 999_999

    t = min(t_x, t_y)

    # Calculate intersection point
    x = cx + t * cos_a
    y = cy + t * sin_a

    {x, y}
  end

  # Create SVG arrowhead
  defp create_arrowhead(x, y, angle, class) do
    # Arrowhead dimensions
    size = 8
    half_width = 3

    # Calculate the three points of the triangle
    cos_a = :math.cos(angle)
    sin_a = :math.sin(angle)

    # Perpendicular to arrow direction
    perp_cos = -sin_a
    perp_sin = cos_a

    # Base center (back from tip)
    base_x = x - size * cos_a
    base_y = y - size * sin_a

    # Two base points
    p1_x = base_x + half_width * perp_cos
    p1_y = base_y + half_width * perp_sin

    p2_x = base_x - half_width * perp_cos
    p2_y = base_y - half_width * perp_sin

    """
    <polygon points="#{x},#{y} #{p1_x},#{p1_y} #{p2_x},#{p2_y}" class="#{class}"/>
    """
  end
end
