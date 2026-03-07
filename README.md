# Julia Simulation Service

Julia Simulation Service is a minimal skeleton for a data-center cooling simulator.
It accepts a plant specification and scenario JSON, runs a deterministic toy model,
and returns time-series signals plus summary metrics.
The simulation engine is isolated as a reusable Julia library.
The HTTP server is a thin wrapper exposing `/simulate` and `/health`.

## Repository Layout

- `simulation/` Julia package for validation + simulation models
- `server/` Julia package exposing the HTTP API
- `examples/` sample `PlantSpec` and `Scenario` JSON files
- `scripts/` helper scripts for local development

## Model Scope (v0)

Implemented model: `chilled_water_v0`.

Plant spec (`PlantSpec`):
- `version`: must be `"chilled_water_v0"`
- `components.chillers`: array of `{id, capacity_kw, cop_nominal}`
- `components.pumps`: array of `{id, max_flow_kg_s, power_kw_at_max}`
- `setpoints.supply_temp_c`
- `assumptions.water_cp_kj_kg_c` (optional, default `4.186`)
- `assumptions.thermal_mass_kj_c` (required)

Scenario (`Scenario`):
- `duration_s` (int), `dt_s` (int, must divide `duration_s`)
- `time_series.it_load_kw`: constant number or points `[{t, value}]`
- `time_series.ambient_c`: constant number or points `[{t, value}]`
- `control.pump_speed`: constant `[0,1]`
- `control.chiller_staging`: must be `"auto"` in v0

## Toy Physics Summary

- Single implicit chilled-water loop (no explicit graph edges in v0).
- Pump flow: `flow = pump_speed * Σ(max_flow_kg_s)`.
- Pump power: cubic affinity approximation `pump_speed^3 * Σ(power_kw_at_max)`.
- Chiller COP: nominal COP adjusted by ambient with linear degradation and clamping.
- Chiller capacity: ambient-adjusted capacity cap.
- Supply temperature tracks setpoint unless capacity-limited.
- Return temperature uses first-order lag:
  `T_return(t+dt) = T_return(t) + alpha * (T_eq - T_return(t))`,
  where `alpha = min(dt/tau, 1)` and `tau = thermal_mass_kj_c / (flow * cp)`.

## API

### `GET /health`

Response (`200`):

```json
{"status":"ok","version":"0.1.0"}
```

### `POST /simulate`

Request body:

```json
{
  "plant": { "...": "PlantSpec" },
  "scenario": { "...": "Scenario" }
}
```

Response (`200`):

```json
{
  "metadata": {"model":"chilled_water_v0","dt_s":60,"duration_s":3600},
  "times_s": [0, 60, 120],
  "signals": {
    "it_load_kw": [600.0, 600.0, 600.0],
    "ambient_c": [31.0, 31.0, 31.0],
    "supply_temp_c": [7.0, 7.0, 7.0],
    "return_temp_c": [8.2, 8.2, 8.2],
    "flow_kg_s": [102.0, 102.0, 102.0],
    "chiller_power_kw": [130.0, 130.0, 130.0],
    "pump_power_kw": [11.0, 11.0, 11.0],
    "total_power_kw": [141.0, 141.0, 141.0],
    "cop_effective": [4.6, 4.6, 4.6]
  },
  "summary": {
    "energy_kwh": 140.0,
    "avg_total_power_kw": 141.0,
    "max_return_temp_c": 8.2,
    "notes": ["Plant maintained supply setpoint throughout the scenario."]
  }
}
```

Validation errors return `400` with:

```json
{"error":"validation_error","messages":["..."]}
```

## Quickstart

From repo root:

0. Choose Julia binary (if `julia` is not on PATH):

```bash
export JULIA_BIN=${JULIA_BIN:-./.venv/bin/julia}
```

1. Instantiate dependencies:

```bash
$JULIA_BIN --project=simulation -e 'using Pkg; Pkg.instantiate()'
$JULIA_BIN --project=server -e 'using Pkg; Pkg.develop(path="../simulation"); Pkg.instantiate()'
```

2. Run tests:

```bash
$JULIA_BIN --project=simulation -e 'using Pkg; Pkg.test()'
$JULIA_BIN --project=server -e 'using Pkg; Pkg.test()'
```

3. Run server:

```bash
./scripts/run_server.sh
```

4. Post example payload:

```bash
./scripts/post_example.sh
```

## Dev Workflow

- Run server: `./scripts/run_server.sh`
- Run simulation tests: `$JULIA_BIN --project=simulation -e 'using Pkg; Pkg.test()'`
- Run server tests: `$JULIA_BIN --project=server -e 'using Pkg; Pkg.test()'`
- Format source (optional, if `JuliaFormatter` is available in your env):

```bash
$JULIA_BIN --project=simulation -e 'using JuliaFormatter; format("simulation/src"); format("simulation/test")'
$JULIA_BIN --project=server -e 'using JuliaFormatter; format("server/src"); format("server/test")'
```

## Extending with New Model Versions

To add a new model version (for example `chilled_water_v1`):

1. Add a new file under `simulation/src/models/` (for example `chilled_water_v1.jl`).
2. Implement a simulation function with the same output contract (`metadata`, `times_s`, `signals`, `summary`).
3. Extend validation in `simulation/src/utils/validation.jl` with version-specific fields.
4. Update dispatch in `simulation/src/models/chilled_water_v0.jl` (or a dedicated dispatcher file) so `simulate` routes by `plant.version`.
5. Add unit tests in `simulation/test/runtests.jl` covering schema and numeric sanity for the new model.

This keeps the HTTP API stable while model internals evolve.
