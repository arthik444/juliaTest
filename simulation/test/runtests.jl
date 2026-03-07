using Test
using SimulationEngine

function base_plant()
    return Dict(
        "version" => "chilled_water_v0",
        "components" => Dict(
            "chillers" => [
                Dict("id" => "ch1", "capacity_kw" => 1000.0, "cop_nominal" => 5.0),
            ],
            "pumps" => [
                Dict("id" => "p1", "max_flow_kg_s" => 100.0, "power_kw_at_max" => 10.0),
            ],
        ),
        "setpoints" => Dict("supply_temp_c" => 10.0),
        "assumptions" => Dict("thermal_mass_kj_c" => 20_000.0),
    )
end

function base_scenario()
    return Dict(
        "duration_s" => 600,
        "dt_s" => 60,
        "time_series" => Dict(
            "it_load_kw" => 500.0,
            "ambient_c" => 25.0,
        ),
        "control" => Dict(
            "pump_speed" => 1.0,
            "chiller_staging" => "auto",
        ),
    )
end

@testset "Schema validation" begin
    plant = base_plant()
    delete!(plant, "version")
    @test_throws SimulationEngine.ValidationError validate_plant_spec(plant)

    scenario = base_scenario()
    scenario["control"]["pump_speed"] = 1.5
    @test_throws SimulationEngine.ValidationError validate_scenario(scenario)
end

@testset "Simulation output shape" begin
    out = simulate(base_plant(), base_scenario())

    n = length(out["times_s"])
    @test n == 11

    expected_signals = [
        "it_load_kw",
        "ambient_c",
        "supply_temp_c",
        "return_temp_c",
        "flow_kg_s",
        "chiller_power_kw",
        "pump_power_kw",
        "total_power_kw",
        "cop_effective",
    ]

    for sig in expected_signals
        @test haskey(out["signals"], sig)
        @test length(out["signals"][sig]) == n
    end
end

@testset "Known-case numeric sanity" begin
    out = simulate(base_plant(), base_scenario())

    avg_power = out["summary"]["avg_total_power_kw"]
    max_return = out["summary"]["max_return_temp_c"]

    @test avg_power > 95.0
    @test avg_power < 130.0
    @test max_return > 10.8
    @test max_return < 12.5
end
