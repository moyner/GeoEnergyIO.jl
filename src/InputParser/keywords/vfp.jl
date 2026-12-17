function vfp_axis(f, units, unit, keyword, name)
    axis = parse_deck_vector(f)
    isempty(axis) && throw(ArgumentError("$keyword has an empty $name axis."))
    all(isfinite, axis) && all(>(0), diff(axis)) ||
        throw(ArgumentError("$keyword $name axis must be finite and strictly increasing."))
    return swap_unit_system!(axis, units, unit)
end

function vfp_values(f, units, flow, axes, keyword)
    dims = length.(axes)
    values = Array{Float64}(undef, length(flow), dims...)
    assigned = falses(dims)
    for _ in CartesianIndices(assigned)
        row = parse_deck_vector(f)
        n = length(axes)
        length(row) == n + length(flow) ||
            throw(ArgumentError("$keyword row must contain $n indices and $(length(flow)) pressures."))
        indices = ntuple(i -> begin
            x = row[i]
            isinteger(x) && 1 <= x <= dims[i] ||
                throw(ArgumentError("$keyword row has invalid index $x on axis $i."))
            Int(x)
        end, n)
        assigned[indices...] && throw(ArgumentError("$keyword repeats row $indices."))
        @views pressures = row[n+1:end]
        all(isfinite, pressures) || throw(ArgumentError("$keyword pressures must be finite."))
        values[:, indices...] = swap_unit_system!(pressures, units, :pressure)
        assigned[indices...] = true
    end
    return values
end

function vfp_table_units(units, label)
    if ismissing(units) || isnothing(units) || isempty(label)
        return units
    end
    return (from = DeckUnitSystem(label), to = units.to)
end

function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:VFPINJ})
    id, depth, rate_type, pressure_type, unit_label, body_type =
        parse_defaulted_line(read_record(f), Any[0, NaN, "", "THP", "", "BHP"])
    rate_type = Symbol(uppercase(rate_type))
    rate_type == :WATER && (rate_type = :WAT)
    id > 0 && isfinite(depth) && rate_type in (:OIL, :WAT, :GAS) ||
        throw(ArgumentError("Invalid VFPINJ table number, datum depth or flow type."))
    (pressure_type, body_type) == ("THP", "BHP") ||
        throw(ArgumentError("VFPINJ requires THP as the pressure axis and BHP in the table."))
    table_units = vfp_table_units(units, unit_label)
    datum_depth = swap_unit_system(depth, table_units, :length)
    flow_unit = rate_type == :GAS ? :gas_rate_surface : :liquid_rate_surface
    flow = vfp_axis(f, table_units, flow_unit, "VFPINJ", "flow")
    thp = vfp_axis(f, table_units, :pressure, "VFPINJ", "THP")
    values = vfp_values(f, table_units, flow, (thp,), "VFPINJ")
    tables = get!(Dict{Int, Any}, data, "VFPINJ")
    tables[id] = (; datum_depth, rate_type, flow, thp, values)
end

function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:VFPPROD})
    id, depth, rate_type, wfr_type, gfr_type, pressure_type, alq_type, unit_label, body_type =
        parse_defaulted_line(read_record(f), Any[0, NaN, "", "", "", "THP", "", "", "BHP"])
    rate_type, wfr_type, gfr_type, alq_type = map(x -> Symbol(uppercase(x)),
        (rate_type, wfr_type, gfr_type, alq_type))
    id > 0 && isfinite(depth) && rate_type in (:OIL, :LIQ, :GAS) ||
        throw(ArgumentError("Invalid VFPPROD table number, datum depth or flow type."))
    wfr_type in (:WCT, :WOR, :WGR) || throw(ArgumentError("Invalid VFPPROD water ratio $wfr_type."))
    gfr_type in (:GOR, :GLR, :OGR) || throw(ArgumentError("Invalid VFPPROD gas ratio $gfr_type."))
    alq_type in (Symbol(""), :NONE, :GRAT, :IGLR, :TGLR, :PUMP, :COMP, :BEAN) ||
        throw(ArgumentError("Invalid VFPPROD lift quantity $alq_type."))
    (pressure_type, body_type) == ("THP", "BHP") ||
        throw(ArgumentError("VFPPROD requires THP as the pressure axis and BHP in the table."))
    table_units = vfp_table_units(units, unit_label)
    datum_depth = swap_unit_system(depth, table_units, :length)
    flow_unit = rate_type == :GAS ? :gas_rate_surface : :liquid_rate_surface
    wfr_unit = wfr_type == :WGR ? :u_rv : :id
    gfr_unit = gfr_type == :OGR ? :u_rv : :u_rs
    alq_unit = alq_type == :GRAT ? :gas_rate_surface :
        alq_type in (:IGLR, :TGLR) ? :u_rs : :id
    flow = vfp_axis(f, table_units, flow_unit, "VFPPROD", "flow")
    thp = vfp_axis(f, table_units, :pressure, "VFPPROD", "THP")
    wfr = vfp_axis(f, table_units, wfr_unit, "VFPPROD", "water ratio")
    gfr = vfp_axis(f, table_units, gfr_unit, "VFPPROD", "gas ratio")
    alq = vfp_axis(f, table_units, alq_unit, "VFPPROD", "lift quantity")
    values = vfp_values(f, table_units, flow, (thp, wfr, gfr, alq), "VFPPROD")
    # A well's lift setting uses the deck units. Its meaning depends on the
    # selected table, which may be defined separately from the well controls.
    alq_scale = swap_unit_system(1.0, units, alq_unit)
    tables = get!(Dict{Int, Any}, data, "VFPPROD")
    tables[id] = (; datum_depth, rate_type, wfr_type, gfr_type, alq_type, alq_scale,
        flow, thp, wfr, gfr, alq, values)
end

function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:NETWORK})
    dims = parse_defaulted_line(read_record(f), [0, 0, 20])
    all(>(0), dims) || throw(ArgumentError("NETWORK dimensions must be positive."))
    data["NETWORK"] = dims
end

function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:BRANPROP})
    records = parse_defaulted_group(f, Any["", "", 0, 0.0, "NONE"])
    for r in records
        !isempty(r[1]) && !isempty(r[2]) && r[1] != r[2] ||
            throw(ArgumentError("BRANPROP requires distinct upstream and downstream nodes."))
        # The branch lift unit depends on the referenced VFPPROD table.
        isfinite(r[4]) || throw(ArgumentError("Non-finite BRANPROP lift setting."))
    end
    push_and_create!(data, "BRANPROP", records)
end

function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:NODEPROP})
    records = parse_defaulted_group(f, Any["", NaN, "NO", "NO", "", "", ""])
    for r in records
        isempty(r[1]) && throw(ArgumentError("Missing NODEPROP node name."))
        if !isnan(r[2])
            r[2] = swap_unit_system(r[2], units, :pressure)
        end
    end
    push_and_create!(data, "NODEPROP", records)
end
