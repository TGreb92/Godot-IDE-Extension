@tool
extends EditorContextMenuPlugin
# =============================================================================	
# Author: GodotIDE Team
# Symbol Navigator
#
# Add Type Annotation - Context Menu
# =============================================================================	
const ICON_PROPERTY := preload("res://addons/_Godot-IDE_/shared_resources/MemberProperty.svg")
const TYPE_RESOLVER := preload("res://addons/_Godot-IDE_/plugins/symbol_navigator/type_resolver.gd")

var _plugin : EditorPlugin = null
var _type_resolver = null


func _init(plugin : EditorPlugin) -> void:
	_plugin = plugin

func _popup_menu(_paths : PackedStringArray) -> void:
	if IDE.is_context_menu_visible("Add Type Annotation"):
		add_context_menu_item("Add Type Annotation", _on_add_type_annotation, ICON_PROPERTY)

func _on_add_type_annotation(_arg : Variant) -> void:
	if !is_instance_valid(_plugin):
		return

	var code_edit := _get_code_edit()
	if !code_edit:
		return

	var caret_line := code_edit.get_caret_line()
	var line_text := code_edit.get_line(caret_line)
	var trimmed := line_text.strip_edges()

	# Only process variable declarations without explicit type
	if !_is_untyped_var_declaration(trimmed):
		push_warning("[Add Type] Line is not an untyped variable declaration")
		return

	var resolved_type := _resolve_type_for_line(trimmed, code_edit, caret_line)
	if resolved_type.is_empty():
		push_warning("[Add Type] Could not determine type for this variable")
		return

	var new_line := _add_type_to_declaration(line_text, resolved_type)
	if new_line == line_text:
		return

	code_edit.begin_complex_operation()
	code_edit.set_line(caret_line, new_line)
	code_edit.end_complex_operation()

func _is_untyped_var_declaration(trimmed_line: String) -> bool:
	# Match var declarations that don't already have a type annotation
	# Matches: var x = ..., var x := ..., @export var x = ..., @onready var x = ...
	# Does NOT match: var x : Type = ..., var x : Type
	var regex := RegEx.new()
	# Has explicit type — skip
	if regex.compile("\\bvar\\s+\\w+\\s*:\\s*\\w+") == OK and regex.search(trimmed_line):
		return false
	# Is a var declaration
	if regex.compile("\\bvar\\s+\\w+\\s*:?=") == OK and regex.search(trimmed_line):
		return true
	return false

func _resolve_type_for_line(trimmed_line: String, code_edit: CodeEdit, line_number: int) -> String:
	var regex := RegEx.new()

	# Check literal types first (no resolver needed)
	# var x = 1 or var x := 1
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(-?\\d+)\\s*$") == OK and regex.search(trimmed_line):
		return "int"
	# var x = 1.0
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(-?\\d+\\.\\d*)\\s*$") == OK and regex.search(trimmed_line):
		return "float"
	# var x = true / false
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(true|false)\\s*$") == OK and regex.search(trimmed_line):
		return "bool"
	# var x = "string"
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*[\"']") == OK and regex.search(trimmed_line):
		return "String"
	# var x = []
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*\\[") == OK and regex.search(trimmed_line):
		return "Array"
	# var x = {}
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*\\{") == OK and regex.search(trimmed_line):
		return "Dictionary"
	# var x = Vector2(...) / Vector3(...) / Color(...) etc.
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(Vector2|Vector2i|Vector3|Vector3i|Vector4|Vector4i|Color|Rect2|Rect2i|Transform2D|Transform3D|Basis|Quaternion|AABB|Plane|Projection|RID|Callable|Signal|NodePath|StringName)\\s*\\(") == OK:
		var match_result := regex.search(trimmed_line)
		if match_result:
			return match_result.get_string(1)
	# var x = TypeName.new()
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(\\w+)\\.new\\s*\\(") == OK:
		var match_result := regex.search(trimmed_line)
		if match_result:
			return match_result.get_string(1)
	# var x = preload("...") — returns Resource
	if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*preload\\s*\\(") == OK and regex.search(trimmed_line):
		return "Resource"

	# Use the type resolver for method calls and variable assignments
	_ensure_resolver()
	if _type_resolver and _type_resolver.is_built():
		var script_path := _get_current_script_path()
		if !script_path.is_empty():
			# Check if assigned from a dotted method call: var x := something.method()
			if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(\\w+)\\.(\\w+)\\s*\\(") == OK:
				var match_result := regex.search(trimmed_line)
				if match_result:
					var caller_name : String = match_result.get_string(1)
					var method_name : String = match_result.get_string(2)
					_type_resolver.invalidate()
					_type_resolver.build_type_map()
					# Try as class name first (static call)
					var resolved : String = _type_resolver.resolve_method_return_type_for_class(caller_name, method_name)
					if !resolved.is_empty():
						return resolved
					# Try as variable — resolve its type, then look up the method
					var caller_type : String = _resolve_var_type_from_editor(code_edit, caller_name, line_number)
					if caller_type.is_empty():
						caller_type = _type_resolver.resolve_variable_type(script_path, caller_name, line_number)
					if !caller_type.is_empty():
						resolved = _type_resolver.resolve_method_return_type_for_class(caller_type, method_name)
						if !resolved.is_empty():
							return resolved
			
			# Check if assigned from a local method call: var x := method()
			if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(\\w+)\\s*\\(") == OK:
				var match_result := regex.search(trimmed_line)
				if match_result:
					var var_name : String = ""
					if regex.compile("\\bvar\\s+(\\w+)") == OK:
						var name_match := regex.search(trimmed_line)
						if name_match:
							var_name = name_match.get_string(1)
					_type_resolver.invalidate()
					_type_resolver.build_type_map()
					var resolved : String = _type_resolver.resolve_variable_type(script_path, var_name, line_number)
					if !resolved.is_empty():
						return resolved
			
			# Check if assigned from another variable: var x := other_var
			if regex.compile("\\bvar\\s+\\w+\\s*:?=\\s*(\\w+)\\s*$") == OK:
				var match_result := regex.search(trimmed_line)
				if match_result:
					var source_var : String = match_result.get_string(1)
					# Search the current editor buffer for the source variable's type
					var resolved : String = _resolve_var_type_from_editor(code_edit, source_var, line_number)
					if !resolved.is_empty():
						return resolved
					# Fall back to type resolver (for saved files)
					resolved = _type_resolver.resolve_variable_type(script_path, source_var, line_number)
					if !resolved.is_empty():
						return resolved

	return ""

func _add_type_to_declaration(line: String, type_name: String) -> String:
	var regex := RegEx.new()
	# Match: [prefix] var name := value → [prefix] var name : Type = value
	# Prefix captures @export, @onready, static, indentation, etc.
	if regex.compile("(.*\\bvar\\s+\\w+)\\s*:=\\s*(.*)") == OK:
		var match_result := regex.search(line)
		if match_result:
			return match_result.get_string(1) + " : " + type_name + " = " + match_result.get_string(2)
	# Match: [prefix] var name = value → [prefix] var name : Type = value
	if regex.compile("(.*\\bvar\\s+\\w+)\\s*=\\s*(.*)") == OK:
		var match_result := regex.search(line)
		if match_result:
			return match_result.get_string(1) + " : " + type_name + " = " + match_result.get_string(2)
	return line

func _resolve_var_type_from_editor(code_edit: CodeEdit, var_name: String, before_line: int) -> String:
	# Scan the editor buffer for a typed declaration of the variable
	var regex := RegEx.new()
	# Match: var name : Type or const name : Type
	if regex.compile("\\b(?:var|const)\\s+" + var_name + "\\s*:\\s*(\\w+)") != OK:
		return ""
	for line_idx in range(mini(before_line, code_edit.get_line_count())):
		var line : String = code_edit.get_line(line_idx)
		var match_result := regex.search(line)
		if match_result:
			return match_result.get_string(1)
	return ""

func _ensure_resolver() -> void:
	if _type_resolver != null:
		return
	# Try to get shared resolver from the panel
	if is_instance_valid(_plugin):
		var panel : Control = _plugin.get(&"_find_references_panel")
		if is_instance_valid(panel):
			var resolver = panel.get(&"_type_resolver")
			if resolver:
				_type_resolver = resolver
				return
	# Create own instance
	_type_resolver = TYPE_RESOLVER.new()
	_type_resolver.build_type_map()

func _get_code_edit() -> CodeEdit:
	var script_editor : ScriptEditor = EditorInterface.get_script_editor()
	if !script_editor:
		return null
	var current_editor : ScriptEditorBase = script_editor.get_current_editor()
	if !current_editor:
		return null
	return current_editor.get_base_editor()

func _get_current_script_path() -> String:
	var script_editor : ScriptEditor = EditorInterface.get_script_editor()
	if !script_editor:
		return ""
	var current_script : Script = script_editor.get_current_script()
	if !current_script:
		return ""
	return current_script.resource_path
