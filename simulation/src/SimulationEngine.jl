module SimulationEngine

using JSON3
using Statistics

include("schema.jl")
include("utils/units.jl")
include("utils/validation.jl")
include("models/chilled_water_v0.jl")

export ValidationError, validate_plant_spec, validate_scenario, simulate, simulate_payload

end
