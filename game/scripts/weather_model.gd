class_name HavenWeatherModel
extends RefCounted
## Deterministic weather derived only from the existing simulation elapsed seconds.
## wind is metres/second; temperature is degrees Celsius; cold_rate is warmth/minute.

const CYCLE_SECONDS := 780.0
const CLEAR_END := 360.0
const FRONT_END := 480.0
const STORM_END := 660.0
const WARNING_SECONDS := 90.0
const CLEAR_COLD_RATE := 4.0
const STORM_COLD_RATE := 10.0

static func sample(elapsed: float) -> Dictionary:
	var safe_elapsed := maxf(0.0, elapsed) if is_finite(elapsed) else 0.0
	var phase := fposmod(safe_elapsed, CYCLE_SECONDS)
	var id := "clear"
	var label := "晴冷"
	var intensity := 0.0
	var next_label := "冷锋逼近"
	var next_in := CLEAR_END - phase
	var warning := phase >= CLEAR_END - WARNING_SECONDS
	if phase >= STORM_END:
		id = "clearing"
		label = "风雪减弱"
		intensity = 1.0 - (phase - STORM_END) / (CYCLE_SECONDS - STORM_END)
		next_label = "晴冷"
		next_in = CYCLE_SECONDS - phase
		warning = false
	elif phase >= FRONT_END:
		id = "storm"
		label = "暴风雪"
		intensity = 1.0
		next_label = "风雪减弱"
		next_in = STORM_END - phase
		warning = false
	elif phase >= CLEAR_END:
		id = "front"
		label = "冷锋逼近"
		intensity = (phase - CLEAR_END) / (FRONT_END - CLEAR_END)
		next_label = "暴风雪"
		next_in = FRONT_END - phase
		warning = true
	intensity = clampf(intensity, 0.0, 1.0)
	return {
		"id":id, "label":label, "intensity":intensity, "severe":id == "storm",
		"temperature":lerpf(-6.0, -16.0, intensity), "wind":lerpf(3.0, 17.0, intensity),
		"cold_rate":lerpf(CLEAR_COLD_RATE, STORM_COLD_RATE, intensity),
		"next_label":next_label, "next_in":next_in, "warning":warning
	}
