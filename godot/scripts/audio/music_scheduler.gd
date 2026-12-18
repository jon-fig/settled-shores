class_name MusicScheduler
extends RefCounted
## Decides when background music plays. Pure timing logic with no engine audio
## calls, so the whole schedule is covered by headless tests.
##
## A cycle is: silence for a randomized gap (60–180 s), fade in, play most of
## the composition, fade out, and go quiet again. Day/night changes never
## interrupt a track: they only choose the composition used by the next cycle,
## which keeps both themes available across a long session.

enum State { SILENT, FADING_IN, PLAYING, FADING_OUT }

## Returned by [method update] when the controller should start the next track.
const ACTION_START := "start"
## Returned when the controller should begin fading the current track out.
const ACTION_FADE_OUT := "fade_out"
const DEFAULT_TRACK_SECONDS := 210.0

var gap_min := 60.0
var gap_max := 180.0
var fade_in_seconds := 8.0
var fade_out_seconds := 8.0

var state := State.SILENT
## Time left in the current state.
var timer := 0.0
var track := ""
var track_length := 0.0
var is_day := true
var rng := RandomNumberGenerator.new()

var _gap := 0.0

func _init(seed_value := 0) -> void:
	if seed_value == 0:
		rng.randomize()
	else:
		rng.seed = seed_value
	_gap = _roll_gap()

## Restarts the schedule in silence. Called when a world becomes playable, so
## music never begins the moment the loading overlay disappears.
func begin() -> void:
	state = State.SILENT
	track = ""
	track_length = 0.0
	_gap = _roll_gap()
	timer = _gap

## Holds the schedule in silence for a while, used when an asset is unavailable
## so a missing file cannot retrigger the start action every frame.
func defer(seconds: float) -> void:
	state = State.SILENT
	track = ""
	track_length = 0.0
	_gap = maxf(seconds, 0.0)
	timer = _gap

## Records the current time of day without disturbing playback. A change takes
## effect only when the next composition is chosen.
func set_phase(daytime: bool) -> void:
	is_day = daytime

## Advances the schedule and reports one optional transition action.
func update(delta: float) -> String:
	if not is_finite(delta) or delta <= 0.0:
		return ""
	timer -= delta
	if timer > 0.0:
		return ""
	match state:
		State.SILENT:
			return ACTION_START
		State.FADING_IN:
			state = State.PLAYING
			timer = maxf(0.0, track_length - fade_in_seconds - fade_out_seconds)
			# A zero timer still needs one update to emit the fade-out.
			return update(0.0001)
		State.PLAYING:
			state = State.FADING_OUT
			timer = fade_out_seconds
			return ACTION_FADE_OUT
		State.FADING_OUT:
			track = ""
			track_length = 0.0
			_gap = _roll_gap()
			state = State.SILENT
			timer = _gap
	return ""

## Called by the controller after it has started the stream for this cycle.
func start_track(id: String, length_seconds: float) -> void:
	track = id
	track_length = length_seconds if is_finite(length_seconds) and length_seconds > 0.0 else DEFAULT_TRACK_SECONDS
	state = State.FADING_IN
	timer = fade_in_seconds

## Music key for the current time of day.
func track_key() -> String:
	return "day" if is_day else "night"

## The gap chosen for the upcoming (or current) silence.
func gap_seconds() -> float:
	return _gap

func _roll_gap() -> float:
	return rng.randf_range(minf(gap_min, gap_max), maxf(gap_min, gap_max))
