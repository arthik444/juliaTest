struct ValidationError <: Exception
    errors::Vector{String}
end

Base.showerror(io::IO, err::ValidationError) = print(io, join(err.errors, "\n"))

function to_plain(value)
    if value isa Dict
        out = Dict{String, Any}()
        for (k, v) in value
            out[string(k)] = to_plain(v)
        end
        return out
    elseif value isa JSON3.Object
        out = Dict{String, Any}()
        for (k, v) in pairs(value)
            out[string(k)] = to_plain(v)
        end
        return out
    elseif value isa JSON3.Array || value isa AbstractVector
        return [to_plain(v) for v in value]
    else
        return value
    end
end

function require_dict(parent::Dict{String, Any}, key::String, path::String, errors::Vector{String})
    if !haskey(parent, key)
        push!(errors, "$path is required")
        return nothing
    end
    value = parent[key]
    if !(value isa Dict{String, Any})
        push!(errors, "$path must be an object")
        return nothing
    end
    return value
end

function require_array(parent::Dict{String, Any}, key::String, path::String, errors::Vector{String})
    if !haskey(parent, key)
        push!(errors, "$path is required")
        return nothing
    end
    value = parent[key]
    if !(value isa Vector)
        push!(errors, "$path must be an array")
        return nothing
    end
    return value
end

function require_string(parent::Dict{String, Any}, key::String, path::String, errors::Vector{String})
    if !haskey(parent, key)
        push!(errors, "$path is required")
        return nothing
    end
    value = parent[key]
    if !(value isa AbstractString)
        push!(errors, "$path must be a string")
        return nothing
    end
    return String(value)
end

function require_number(parent::Dict{String, Any}, key::String, path::String, errors::Vector{String})
    if !haskey(parent, key)
        push!(errors, "$path is required")
        return nothing
    end
    value = parent[key]
    if !(value isa Real)
        push!(errors, "$path must be a number")
        return nothing
    end
    return Float64(value)
end

function require_int(parent::Dict{String, Any}, key::String, path::String, errors::Vector{String})
    if !haskey(parent, key)
        push!(errors, "$path is required")
        return nothing
    end
    value = parent[key]
    if !(value isa Integer)
        push!(errors, "$path must be an integer")
        return nothing
    end
    return Int(value)
end

function require_number_or_default(parent::Dict{String, Any}, key::String, default::Float64, path::String, errors::Vector{String})
    if !haskey(parent, key)
        return default
    end
    value = parent[key]
    if !(value isa Real)
        push!(errors, "$path must be a number")
        return default
    end
    return Float64(value)
end

function normalize_series(raw_series, duration_s::Int, path::String, errors::Vector{String})
    if raw_series isa Real
        return Dict{String, Any}("kind" => "constant", "value" => Float64(raw_series))
    end

    if !(raw_series isa Vector)
        push!(errors, "$path must be either a number or an array of {t, value}")
        return Dict{String, Any}("kind" => "invalid")
    end

    if isempty(raw_series)
        push!(errors, "$path point list must not be empty")
        return Dict{String, Any}("kind" => "invalid")
    end

    points = Vector{Tuple{Int, Float64}}()
    prev_t = -1

    for (idx, point_raw) in enumerate(raw_series)
        point = to_plain(point_raw)
        if !(point isa Dict{String, Any})
            push!(errors, "$path[$idx] must be an object")
            continue
        end

        if !haskey(point, "t") || !(point["t"] isa Integer)
            push!(errors, "$path[$idx].t must be an integer")
            continue
        end
        if !haskey(point, "value") || !(point["value"] isa Real)
            push!(errors, "$path[$idx].value must be a number")
            continue
        end

        t = Int(point["t"])
        value = Float64(point["value"])

        if t < 0 || t > duration_s
            push!(errors, "$path[$idx].t must be in [0, duration_s]")
        end
        if t <= prev_t
            push!(errors, "$path must have strictly increasing t values")
        end

        push!(points, (t, value))
        prev_t = t
    end

    if !isempty(points) && first(points)[1] != 0
        push!(errors, "$path first point must start at t=0")
    end

    return Dict{String, Any}("kind" => "points", "points" => points)
end

function materialize_series(series::Dict{String, Any}, times_s::Vector{Int})
    kind = get(series, "kind", "invalid")
    if kind == "constant"
        return fill(Float64(series["value"]), length(times_s))
    end
    if kind != "points"
        return fill(NaN, length(times_s))
    end

    points = series["points"]::Vector{Tuple{Int, Float64}}
    ts = [p[1] for p in points]
    vals = [p[2] for p in points]

    out = Vector{Float64}(undef, length(times_s))
    for (i, t) in enumerate(times_s)
        if t <= ts[1]
            out[i] = vals[1]
        elseif t >= ts[end]
            out[i] = vals[end]
        else
            left = searchsortedlast(ts, t)
            t0, v0 = ts[left], vals[left]
            t1, v1 = ts[left + 1], vals[left + 1]
            frac = (t - t0) / (t1 - t0)
            out[i] = v0 + frac * (v1 - v0)
        end
    end

    return out
end

function validate_plant_spec(raw_plant)
    errors = String[]
    plant = to_plain(raw_plant)
    if !(plant isa Dict{String, Any})
        throw(ValidationError(["plant must be an object"]))
    end

    version = require_string(plant, "version", "plant.version", errors)
    if !isnothing(version) && version != MODEL_CHILLED_WATER_V0
        push!(errors, "plant.version must be '$MODEL_CHILLED_WATER_V0'")
    end

    components = require_dict(plant, "components", "plant.components", errors)
    setpoints = require_dict(plant, "setpoints", "plant.setpoints", errors)

    assumptions = haskey(plant, "assumptions") ? to_plain(plant["assumptions"]) : Dict{String, Any}()
    if !(assumptions isa Dict{String, Any})
        push!(errors, "plant.assumptions must be an object")
        assumptions = Dict{String, Any}()
    end

    chillers_norm = Vector{Dict{String, Any}}()
    pumps_norm = Vector{Dict{String, Any}}()

    if !isnothing(components)
        chillers = require_array(components, "chillers", "plant.components.chillers", errors)
        pumps = require_array(components, "pumps", "plant.components.pumps", errors)

        if !isnothing(chillers)
            if isempty(chillers)
                push!(errors, "plant.components.chillers must contain at least one chiller")
            end
            for (idx, ch_raw) in enumerate(chillers)
                ch = to_plain(ch_raw)
                if !(ch isa Dict{String, Any})
                    push!(errors, "plant.components.chillers[$idx] must be an object")
                    continue
                end
                id = require_string(ch, "id", "plant.components.chillers[$idx].id", errors)
                capacity_kw = require_number(ch, "capacity_kw", "plant.components.chillers[$idx].capacity_kw", errors)
                cop_nominal = require_number(ch, "cop_nominal", "plant.components.chillers[$idx].cop_nominal", errors)
                if !isnothing(capacity_kw) && capacity_kw <= 0
                    push!(errors, "plant.components.chillers[$idx].capacity_kw must be > 0")
                end
                if !isnothing(cop_nominal) && cop_nominal <= 0
                    push!(errors, "plant.components.chillers[$idx].cop_nominal must be > 0")
                end
                if !(isnothing(id) || isnothing(capacity_kw) || isnothing(cop_nominal))
                    push!(chillers_norm, Dict(
                        "id" => id,
                        "capacity_kw" => capacity_kw,
                        "cop_nominal" => cop_nominal,
                    ))
                end
            end
        end

        if !isnothing(pumps)
            if isempty(pumps)
                push!(errors, "plant.components.pumps must contain at least one pump")
            end
            for (idx, p_raw) in enumerate(pumps)
                p = to_plain(p_raw)
                if !(p isa Dict{String, Any})
                    push!(errors, "plant.components.pumps[$idx] must be an object")
                    continue
                end
                id = require_string(p, "id", "plant.components.pumps[$idx].id", errors)
                max_flow = require_number(p, "max_flow_kg_s", "plant.components.pumps[$idx].max_flow_kg_s", errors)
                power_kw = require_number(p, "power_kw_at_max", "plant.components.pumps[$idx].power_kw_at_max", errors)
                if !isnothing(max_flow) && max_flow <= 0
                    push!(errors, "plant.components.pumps[$idx].max_flow_kg_s must be > 0")
                end
                if !isnothing(power_kw) && power_kw < 0
                    push!(errors, "plant.components.pumps[$idx].power_kw_at_max must be >= 0")
                end
                if !(isnothing(id) || isnothing(max_flow) || isnothing(power_kw))
                    push!(pumps_norm, Dict(
                        "id" => id,
                        "max_flow_kg_s" => max_flow,
                        "power_kw_at_max" => power_kw,
                    ))
                end
            end
        end
    end

    supply_temp_c = nothing
    if !isnothing(setpoints)
        supply_temp_c = require_number(setpoints, "supply_temp_c", "plant.setpoints.supply_temp_c", errors)
    end

    water_cp = require_number_or_default(
        assumptions,
        "water_cp_kj_kg_c",
        4.186,
        "plant.assumptions.water_cp_kj_kg_c",
        errors,
    )
    thermal_mass = require_number(assumptions, "thermal_mass_kj_c", "plant.assumptions.thermal_mass_kj_c", errors)

    if water_cp <= 0
        push!(errors, "plant.assumptions.water_cp_kj_kg_c must be > 0")
    end
    if !isnothing(thermal_mass) && thermal_mass <= 0
        push!(errors, "plant.assumptions.thermal_mass_kj_c must be > 0")
    end

    if !isempty(errors)
        throw(ValidationError(errors))
    end

    return Dict{String, Any}(
        "version" => version,
        "components" => Dict(
            "chillers" => chillers_norm,
            "pumps" => pumps_norm,
        ),
        "setpoints" => Dict("supply_temp_c" => supply_temp_c),
        "assumptions" => Dict(
            "water_cp_kj_kg_c" => water_cp,
            "thermal_mass_kj_c" => thermal_mass,
        ),
    )
end

function validate_scenario(raw_scenario)
    errors = String[]
    scenario = to_plain(raw_scenario)
    if !(scenario isa Dict{String, Any})
        throw(ValidationError(["scenario must be an object"]))
    end

    duration_s = require_int(scenario, "duration_s", "scenario.duration_s", errors)
    dt_s = require_int(scenario, "dt_s", "scenario.dt_s", errors)

    if !isnothing(duration_s) && duration_s <= 0
        push!(errors, "scenario.duration_s must be > 0")
    end
    if !isnothing(dt_s) && dt_s <= 0
        push!(errors, "scenario.dt_s must be > 0")
    end
    if !(isnothing(duration_s) || isnothing(dt_s)) && duration_s % dt_s != 0
        push!(errors, "scenario.duration_s must be divisible by scenario.dt_s")
    end

    time_series = require_dict(scenario, "time_series", "scenario.time_series", errors)
    control = require_dict(scenario, "control", "scenario.control", errors)

    it_load_series = Dict{String, Any}("kind" => "invalid")
    ambient_series = Dict{String, Any}("kind" => "invalid")

    if !(isnothing(time_series) || isnothing(duration_s))
        if !haskey(time_series, "it_load_kw")
            push!(errors, "scenario.time_series.it_load_kw is required")
        else
            it_load_series = normalize_series(time_series["it_load_kw"], duration_s, "scenario.time_series.it_load_kw", errors)
        end

        if !haskey(time_series, "ambient_c")
            push!(errors, "scenario.time_series.ambient_c is required")
        else
            ambient_series = normalize_series(time_series["ambient_c"], duration_s, "scenario.time_series.ambient_c", errors)
        end
    end

    pump_speed = nothing
    chiller_staging = nothing
    if !isnothing(control)
        pump_speed = require_number(control, "pump_speed", "scenario.control.pump_speed", errors)
        chiller_staging = require_string(control, "chiller_staging", "scenario.control.chiller_staging", errors)

        if !isnothing(pump_speed) && (pump_speed < 0 || pump_speed > 1)
            push!(errors, "scenario.control.pump_speed must be between 0 and 1")
        end
        if !isnothing(chiller_staging) && chiller_staging != "auto"
            push!(errors, "scenario.control.chiller_staging must be 'auto' in v0")
        end
    end

    if !isempty(errors)
        throw(ValidationError(errors))
    end

    return Dict{String, Any}(
        "duration_s" => duration_s,
        "dt_s" => dt_s,
        "time_series" => Dict(
            "it_load_kw" => it_load_series,
            "ambient_c" => ambient_series,
        ),
        "control" => Dict(
            "pump_speed" => pump_speed,
            "chiller_staging" => chiller_staging,
        ),
    )
end
