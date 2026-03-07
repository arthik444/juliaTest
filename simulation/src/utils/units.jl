"""Integrate kW samples over fixed dt (seconds) into kWh using left Riemann sum."""
function integrate_kw_to_kwh(signal_kw::AbstractVector{<:Real}, dt_s::Integer)
    if length(signal_kw) <= 1
        return 0.0
    end
    return sum(signal_kw[1:(end - 1)]) * dt_s / 3600.0
end
