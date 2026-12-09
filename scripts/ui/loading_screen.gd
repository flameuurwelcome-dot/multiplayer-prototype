extends CanvasLayer

@onready var _heading: Label = %Heading
@onready var _status: Label = %Status
@onready var _bar: ProgressBar = %Progress
@onready var _detail: Label = %Detail
@onready var _shaders: Label = %Shaders
var _first_pipeline_count := 0


func begin(heading: String) -> void:
	_heading.text = heading
	_first_pipeline_count = _pipeline_count()
	stage("Getting ready…")
	show()


func stage(status: String, fraction := -1.0, detail := "") -> void:
	_status.text = status
	progress(fraction, detail)


func progress(fraction: float, detail := "") -> void:
	_bar.indeterminate = fraction < 0.0
	_bar.value = clampf(fraction, 0.0, 1.0) * 100.0
	_detail.text = detail


func _process(_delta: float) -> void:
	if visible:
		_shaders.text = "%d shader pipelines compiled this load" % maxi(0, _pipeline_count() - _first_pipeline_count)


func _pipeline_count() -> int:
	var count := 0
	for kind: int in [
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION,
	]:
		count += RenderingServer.get_rendering_info(kind)
	return count
