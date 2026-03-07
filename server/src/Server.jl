module Server

using HTTP
using JSON3
using SimulationEngine

const SERVICE_VERSION = "0.1.0"

function json_response(status::Integer, body)
    return HTTP.Response(status, ["Content-Type" => "application/json"], JSON3.write(body))
end

function route_health()
    return json_response(200, Dict("status" => "ok", "version" => SERVICE_VERSION))
end

function route_simulate(req::HTTP.Request)
    if isempty(req.body)
        return json_response(400, Dict(
            "error" => "validation_error",
            "messages" => ["Request body is empty"],
        ))
    end

    try
        payload = JSON3.read(String(req.body))
        output = simulate_payload(payload)
        return json_response(200, output)
    catch err
        if err isa SimulationEngine.ValidationError
            return json_response(400, Dict(
                "error" => "validation_error",
                "messages" => err.errors,
            ))
        elseif err isa JSON3.Error
            return json_response(400, Dict(
                "error" => "validation_error",
                "messages" => ["Malformed JSON body"],
            ))
        end

        return json_response(500, Dict(
            "error" => "internal_error",
            "message" => sprint(showerror, err),
        ))
    end
end

function router(req::HTTP.Request)
    method = String(req.method)
    target = String(req.target)
    path = split(target, '?'; limit = 2)[1]
    if isempty(path)
        path = "/"
    end

    if method == "GET" && path == "/health"
        return route_health()
    elseif method == "POST" && path == "/simulate"
        return route_simulate(req)
    else
        return json_response(404, Dict("error" => "not_found", "path" => path))
    end
end

function start(; host::AbstractString = "127.0.0.1", port::Integer = 8080, verbose::Bool = true)
    return HTTP.serve(router, host, port; verbose = verbose)
end

if abspath(PROGRAM_FILE) == @__FILE__
    host = get(ENV, "HOST", "127.0.0.1")
    port = parse(Int, get(ENV, "PORT", "8080"))
    start(host = host, port = port)
end

end
