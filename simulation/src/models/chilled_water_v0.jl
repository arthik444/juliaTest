function simulate_chilled_water_v0(plant::Dict{String, Any}, scenario::Dict{String, Any})
    dt_s = scenario["dt_s"]
    duration_s = scenario["duration_s"]
    times_s = collect(0:dt_s:duration_s)
    n = length(times_s)

    cp_kj_kg_c = plant["assumptions"]["water_cp_kj_kg_c"]
    thermal_mass_kj_c = plant["assumptions"]["thermal_mass_kj_c"]
    supply_setpoint_c = plant["setpoints"]["supply_temp_c"]

    chillers = plant["components"]["chillers"]
    pumps = plant["components"]["pumps"]

    total_nominal_capacity_kw = sum(ch["capacity_kw"] for ch in chillers)
    weighted_cop_sum = sum(ch["capacity_kw"] * ch["cop_nominal"] for ch in chillers)
    nominal_cop = weighted_cop_sum / max(total_nominal_capacity_kw, 1e-6)

    total_max_flow_kg_s = sum(p["max_flow_kg_s"] for p in pumps)
    total_pump_power_at_max_kw = sum(p["power_kw_at_max"] for p in pumps)

    pump_speed = scenario["control"]["pump_speed"]

    it_load_kw = materialize_series(scenario["time_series"]["it_load_kw"], times_s)
    ambient_c = materialize_series(scenario["time_series"]["ambient_c"], times_s)

    supply_temp_c = Vector{Float64}(undef, n)
    return_temp_c = Vector{Float64}(undef, n)
    flow_kg_s = Vector{Float64}(undef, n)
    chiller_power_kw = Vector{Float64}(undef, n)
    pump_power_kw = Vector{Float64}(undef, n)
    total_power_kw = Vector{Float64}(undef, n)
    cop_effective = Vector{Float64}(undef, n)

    init_flow = max(total_max_flow_kg_s * pump_speed, 1e-6)
    initial_delta_t = it_load_kw[1] / max(init_flow * cp_kj_kg_c, 1e-6)
    t_return = supply_setpoint_c + max(initial_delta_t, 0.0)

    capacity_limited_steps = 0

    for i in eachindex(times_s)
        q_it_kw = it_load_kw[i]
        amb_c = ambient_c[i]

        flow = clamp(pump_speed, 0.0, 1.0) * total_max_flow_kg_s
        pump_kw = total_pump_power_at_max_kw * (clamp(pump_speed, 0.0, 1.0)^3)

        cop_ambient_factor = clamp(1.0 - 0.01 * (amb_c - 25.0), 0.55, 1.15)
        cop_now = clamp(nominal_cop * cop_ambient_factor, 1.2, 12.0)

        cap_ambient_factor = clamp(1.0 - 0.006 * (amb_c - 25.0), 0.65, 1.10)
        available_capacity_kw = total_nominal_capacity_kw * cap_ambient_factor

        denom = flow * cp_kj_kg_c

        local_supply_c = t_return
        q_removed_kw = 0.0

        if denom > 1e-6
            min_supply_by_capacity_c = t_return - available_capacity_kw / denom
            local_supply_c = max(supply_setpoint_c, min_supply_by_capacity_c)
            local_supply_c = min(local_supply_c, t_return)
            q_removed_kw = denom * max(t_return - local_supply_c, 0.0)
        end

        if local_supply_c > supply_setpoint_c + 1e-6
            capacity_limited_steps += 1
        end

        if i < n
            if denom > 1e-6
                delta_t_load = q_it_kw / denom
                t_eq = local_supply_c + delta_t_load
                tau_s = max(dt_s, thermal_mass_kj_c / denom)
                alpha = min(dt_s / tau_s, 1.0)
                t_return = t_return + alpha * (t_eq - t_return)
            else
                # With no flow, use pure thermal-mass heating.
                t_return = t_return + dt_s * q_it_kw / max(thermal_mass_kj_c, 1e-6)
            end
        end

        supply_temp_c[i] = local_supply_c
        return_temp_c[i] = t_return
        flow_kg_s[i] = flow
        cop_effective[i] = cop_now

        chiller_kw = q_removed_kw / max(cop_now, 1e-6)
        chiller_power_kw[i] = chiller_kw
        pump_power_kw[i] = pump_kw
        total_power_kw[i] = chiller_kw + pump_kw
    end

    notes = String[]
    if capacity_limited_steps > 0
        push!(notes, "Chiller capacity limit hit for $capacity_limited_steps of $n steps; supply temperature rose above setpoint.")
    else
        push!(notes, "Plant maintained supply setpoint throughout the scenario.")
    end

    energy_kwh = integrate_kw_to_kwh(total_power_kw, dt_s)

    return Dict{String, Any}(
        "metadata" => Dict(
            "model" => MODEL_CHILLED_WATER_V0,
            "dt_s" => dt_s,
            "duration_s" => duration_s,
        ),
        "times_s" => times_s,
        "signals" => Dict(
            "it_load_kw" => it_load_kw,
            "ambient_c" => ambient_c,
            "supply_temp_c" => supply_temp_c,
            "return_temp_c" => return_temp_c,
            "flow_kg_s" => flow_kg_s,
            "chiller_power_kw" => chiller_power_kw,
            "pump_power_kw" => pump_power_kw,
            "total_power_kw" => total_power_kw,
            "cop_effective" => cop_effective,
        ),
        "summary" => Dict(
            "energy_kwh" => energy_kwh,
            "avg_total_power_kw" => mean(total_power_kw),
            "max_return_temp_c" => maximum(return_temp_c),
            "notes" => notes,
        ),
    )
end

function simulate(raw_plant, raw_scenario)
    plant = validate_plant_spec(raw_plant)
    scenario = validate_scenario(raw_scenario)

    if plant["version"] == MODEL_CHILLED_WATER_V0
        return simulate_chilled_water_v0(plant, scenario)
    end

    throw(ValidationError(["Unsupported plant.version: $(plant["version"])"]))
end

function simulate_payload(raw_payload)
    payload = to_plain(raw_payload)
    if !(payload isa Dict{String, Any})
        throw(ValidationError(["Request body must be an object with 'plant' and 'scenario'"]))
    end

    errors = String[]
    if !haskey(payload, "plant")
        push!(errors, "plant is required")
    end
    if !haskey(payload, "scenario")
        push!(errors, "scenario is required")
    end
    if !isempty(errors)
        throw(ValidationError(errors))
    end

    return simulate(payload["plant"], payload["scenario"])
end
