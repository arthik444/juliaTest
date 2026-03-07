using Test
using HTTP
using JSON3
using Server

function to_plain(value)
    if value isa JSON3.Object
        out = Dict{String, Any}()
        for (k, v) in pairs(value)
            out[string(k)] = to_plain(v)
        end
        return out
    elseif value isa JSON3.Array
        return [to_plain(v) for v in value]
    else
        return value
    end
end

function example_payload()
    return Dict(
        "plant" => Dict(
            "version" => "chilled_water_v0",
            "components" => Dict(
                "chillers" => [
                    Dict("id" => "ch1", "capacity_kw" => 1200.0, "cop_nominal" => 5.2),
                ],
                "pumps" => [
                    Dict("id" => "p1", "max_flow_kg_s" => 130.0, "power_kw_at_max" => 15.0),
                ],
            ),
            "setpoints" => Dict("supply_temp_c" => 8.0),
            "assumptions" => Dict("thermal_mass_kj_c" => 25_000.0),
        ),
        "scenario" => Dict(
            "duration_s" => 600,
            "dt_s" => 60,
            "time_series" => Dict(
                "it_load_kw" => 550.0,
                "ambient_c" => 30.0,
            ),
            "control" => Dict(
                "pump_speed" => 0.8,
                "chiller_staging" => "auto",
            ),
        ),
    )
end

@testset "Server routes" begin
    port = 18_000 + rand(1:1000)
    listener = HTTP.serve!(Server.router, "127.0.0.1", port; verbose = false)

    try
        health = HTTP.get("http://127.0.0.1:$port/health")
        @test health.status == 200
        health_body = to_plain(JSON3.read(String(health.body)))
        @test health_body["status"] == "ok"

        payload = example_payload()
        sim = HTTP.post(
            "http://127.0.0.1:$port/simulate",
            ["Content-Type" => "application/json"],
            JSON3.write(payload),
        )
        @test sim.status == 200
        sim_body = to_plain(JSON3.read(String(sim.body)))
        @test haskey(sim_body, "signals")
        @test haskey(sim_body, "summary")

        bad = HTTP.post(
            "http://127.0.0.1:$port/simulate",
            ["Content-Type" => "application/json"],
            JSON3.write(Dict("scenario" => payload["scenario"])),
            status_exception = false,
        )
        @test bad.status == 400
        bad_body = to_plain(JSON3.read(String(bad.body)))
        @test bad_body["error"] == "validation_error"
    finally
        close(listener)
    end
end
