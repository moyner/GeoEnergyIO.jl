# Division and unit names can contain '/'. The final unquoted slash
# terminates a UDQ record, optionally followed by descriptive text.
function read_udq_record(f)
    lines = String[]
    while !eof(f)
        line = readline(f)
        comment = find_unquoted(line, "--")
        isnothing(comment) || (line = line[1:prevind(line, comment)])
        quoted = false
        delimiter = nothing
        for i in eachindex(line)
            if line[i] == '\''
                quoted = !quoted
            elseif line[i] == '/' && !quoted
                delimiter = i
            end
        end
        if !isnothing(delimiter)
            line = line[1:prevind(line, delimiter)]
        end
        isempty(strip(line)) || push!(lines, strip(line))
        isnothing(delimiter) || break
    end
    return lines
end

function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:UDQ})
    records = get!(data, "UDQ", String[])
    while true
        record = read_udq_record(f)
        isempty(record) && break
        push!(records, strip(join(record, " ")))
    end
end

# Preserve the original deck expressions. In particular, '?' is the set
# selected by the condition, and numeric fields can be runtime UDQ values.
# Parsing the body as an ordinary step would apply it unconditionally.
function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:ACTIONX})
    header = read_record(f)
    isempty(header) && throw(ArgumentError("Missing ACTIONX header."))
    name, count, wait = parse_defaulted_line(header, Any["", 1, 0.0])
    !isempty(name) && count >= 0 && isfinite(wait) && wait >= 0 ||
        throw(ArgumentError("Invalid ACTIONX header: $header"))
    wait = swap_unit_system(wait, units, :time)
    conditions = String[]
    while true
        record = read_record(f)
        isempty(record) && break
        push!(conditions, strip(join(record, " ")))
    end
    isempty(conditions) && throw(ArgumentError("ACTIONX $name requires a condition."))
    body = String[]
    while !eof(f)
        line = readline(f)
        pos = find_unquoted(line, "--")
        isnothing(pos) || (line = line[1:prevind(line, pos)])
        line = strip(line)
        isempty(line) && continue
        if occursin(r"^ENDACTIO(?:\s|/|$)"i, line)
            isempty(body) && throw(ArgumentError("Empty ACTIONX $name body."))
            action = (; name = String(name), count, wait, conditions, body)
            push_and_create!(data, "ACTIONX", (action,))
            return
        end
        if occursin(r"^(?:ACTIONX|DATES|TIME|TSTEP|END)(?:\s|/|$)"i, line)
            throw(ArgumentError("Unexpected '$line' before ENDACTIO for ACTIONX $name."))
        end
        push!(body, line)
    end
    throw(ArgumentError("Missing ENDACTIO for ACTIONX $name."))
end

function parse_keyword!(data, outer_data, units, cfg, f, ::Val{:ENDACTIO})
    throw(ArgumentError("ENDACTIO without ACTIONX."))
end

struct ActionRecordInput{F}
    input::IOBuffer
    resolve::F
end

read_record(f::ActionRecordInput) = read_record(f.input)
numeric_resolver(f::ActionRecordInput) = f.resolve

"""
    parse_action_records(data, key, records; resolve = nothing)

Apply ordinary schedule defaults and units. For numeric fields containing a
UDQ, `resolve(target, variable)` must return the value in deck units. String
fields, including group names and reinjection sources, are always literal.
"""
function parse_action_records(outer_data, key, records; resolve = nothing)
    units = (from = DeckUnitSystem(current_unit_system(outer_data)), to = DeckUnitSystem(:si))
    cfg = ParserVerbosityConfig(silent = true)
    input = IOBuffer(join(records, " /\n") * " /\n/\n")
    step = OrderedDict{String, Any}()
    parse_keyword!(step, outer_data, units, cfg, ActionRecordInput(input, resolve), Val(Symbol(key)))
    return step
end
