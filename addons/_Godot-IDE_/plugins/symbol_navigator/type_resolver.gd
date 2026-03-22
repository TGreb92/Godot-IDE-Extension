@tool
extends RefCounted
# =============================================================================	
# Author: TGreb92
# Symbol Navigator
#
# Type resolver - scans project .gd files to build a type map for inheritance-aware filtering
# =============================================================================	

var _is_built := false

# class_name -> file_path
var _class_to_file := {}
# file_path -> class_name (or filename fallback)
var _file_to_class := {}
# class_name -> extends class_name
var _inheritance := {}
# class_name -> { methods: Array[String], properties: Array[String], signals: Array[String] }
var _class_members := {}
# class_name -> { method_name: return_type }
var _method_return_types : Dictionary = {}
# file_path -> Array[Dictionary] of typed variables { name, type, line }
var _file_typed_vars := {}
# Known enum names (treated as types)
var _known_enums : Dictionary = {}
# Enum value -> enum name (e.g. "UP" -> "testEnum")
var _enum_values : Dictionary = {}

var _regex_class_name : RegEx
var _regex_extends : RegEx
var _regex_func : RegEx
var _regex_var : RegEx
var _regex_signal : RegEx
var _regex_typed_var : RegEx
var _regex_typed_param : RegEx
var _regex_for_typed : RegEx
var _regex_return_type : RegEx
var _regex_enum : RegEx
var _regex_inferred_var : RegEx
var _regex_var_assignment : RegEx

func _init() -> void:
	_regex_class_name = RegEx.new()
	_regex_class_name.compile("^class_name\\s+(\\w+)")

	_regex_extends = RegEx.new()
	_regex_extends.compile("^extends\\s+(\\w+)")

	_regex_func = RegEx.new()
	_regex_func.compile("^(?:static\\s+)?func\\s+(\\w+)\\s*\\(")

	_regex_var = RegEx.new()
	_regex_var.compile("^(?:@export(?:\\([^)]*\\))?\\s+|@onready\\s+)*var\\s+(\\w+)")

	_regex_signal = RegEx.new()
	_regex_signal.compile("^signal\\s+(\\w+)")

	_regex_typed_var = RegEx.new()
	_regex_typed_var.compile("^(?:@export(?:\\([^)]*\\))?\\s+|@onready\\s+)*var\\s+(\\w+)\\s*:\\s*(\\w+)")

	_regex_typed_param = RegEx.new()
	_regex_typed_param.compile("(\\w+)\\s*:\\s*(\\w+)")

	_regex_for_typed = RegEx.new()
	_regex_for_typed.compile("^\\s*for\\s+(\\w+)\\s*:\\s*(\\w+)\\s+in\\b")

	_regex_return_type = RegEx.new()
	_regex_return_type.compile("^(?:static\\s+)?func\\s+\\w+\\s*\\([^)]*\\)\\s*->\\s*(\\w+)")

	_regex_enum = RegEx.new()
	_regex_enum.compile("^enum\\s+(\\w+)\\s*\\{")

	# var x := method() or var x = method()
	_regex_inferred_var = RegEx.new()
	_regex_inferred_var.compile("^var\\s+(\\w+)\\s*:?=\\s*(\\w+)\\s*\\(")

	# var x := other_var or var x = other_var (no parentheses — variable assignment)
	_regex_var_assignment = RegEx.new()
	_regex_var_assignment.compile("^var\\s+(\\w+)\\s*:?=\\s*(\\w+)\\s*$")


func build_type_map() -> void:
	_class_to_file.clear()
	_file_to_class.clear()
	_inheritance.clear()
	_class_members.clear()
	_method_return_types.clear()
	_file_typed_vars.clear()
	_known_enums.clear()
	_enum_values.clear()

	var fs : EditorFileSystem = EditorInterface.get_resource_filesystem()
	if not fs:
		_is_built = true
		return

	var root : EditorFileSystemDirectory = fs.get_filesystem()
	if root:
		_scan_directory(root)

	_is_built = true


func invalidate() -> void:
	_is_built = false


func is_built() -> bool:
	return _is_built


func get_class_for_file(file_path: String) -> String:
	if _file_to_class.has(file_path):
		return _file_to_class[file_path]
	var fallback_name := file_path.get_file().get_basename()
	return fallback_name


func is_known_type(name: String) -> bool:
	return _class_to_file.has(name) or ClassDB.class_exists(name) or _known_enums.has(name)

func inherits_from(child_class: String, parent_class: String) -> bool:
	if child_class == parent_class:
		return true

	# Check custom inheritance chain
	var current := child_class
	var visited := {}
	while _inheritance.has(current):
		current = _inheritance[current]
		if current == parent_class:
			return true
		if visited.has(current):
			break
		visited[current] = true

	# Check if we reached a built-in class; continue with ClassDB
	if ClassDB.class_exists(current):
		if ClassDB.is_parent_class(current, parent_class):
			return true

	# Also check if child_class itself is built-in
	if ClassDB.class_exists(child_class):
		if ClassDB.is_parent_class(child_class, parent_class):
			return true

	return false


func find_origin_type(symbol: String, current_file: String) -> String:
	if not _is_built:
		build_type_map()

	# First check the current file's class
	var current_class := get_class_for_file(current_file)
	if _class_defines_symbol(current_class, symbol):
		return current_class

	# Walk up inheritance from current file's class
	var parent := _get_parent_class(current_class)
	while not parent.is_empty():
		if _class_defines_symbol(parent, symbol):
			return parent
		parent = _get_parent_class(parent)

	# Search all known classes
	for known_class in _class_members:
		if _class_defines_symbol(known_class, symbol):
			return known_class

	# Check built-in classes via ClassDB
	var base_class := current_class
	while not base_class.is_empty():
		if ClassDB.class_exists(base_class):
			if ClassDB.class_has_method(base_class, symbol) or ClassDB.class_has_signal(base_class, symbol):
				return base_class
		base_class = _get_parent_class(base_class)

	return ""


func resolve_variable_type(file_path: String, var_name: String, context_line: int) -> String:
	if not _is_built:
		build_type_map()

	if _file_typed_vars.has(file_path):
		var typed_vars : Array = _file_typed_vars[file_path]
		var best_match := ""
		var best_line := -1
		for entry in typed_vars:
			if entry["name"] == var_name and entry["line"] <= context_line:
				if entry["line"] > best_line:
					best_line = entry["line"]
					best_match = entry["type"]

		if not best_match.is_empty():
			return best_match

	return ""


func _scan_directory(dir: EditorFileSystemDirectory) -> void:
	# Scan files
	for i in dir.get_file_count():
		var file_path := dir.get_file_path(i)
		if file_path.ends_with(".gd"):
			_parse_file(file_path)

	# Recurse subdirectories
	for i in dir.get_subdir_count():
		_scan_directory(dir.get_subdir(i))


func _parse_file(file_path: String) -> void:
	var file := FileAccess.open(file_path, FileAccess.READ)
	if not file:
		return

	var content := file.get_as_text()
	file.close()

	var lines := content.split("\n")
	var class_name_found := ""
	var extends_found := ""
	var methods : Array[String] = []
	var properties : Array[String] = []
	var signals_list : Array[String] = []
	var typed_vars : Array[Dictionary] = []
	var return_types : Dictionary = {}

	for line_idx in lines.size():
		var line : String = lines[line_idx].strip_edges()

		# Skip comments and empty lines
		if line.begins_with("#") or line.is_empty():
			continue

		# class_name
		var match_result : RegExMatch = _regex_class_name.search(line)
		if match_result:
			class_name_found = match_result.get_string(1)
			continue

		# extends
		match_result = _regex_extends.search(line)
		if match_result:
			extends_found = match_result.get_string(1)
			continue

		# signal
		match_result = _regex_signal.search(line)
		if match_result:
			signals_list.append(match_result.get_string(1))
			continue

		# enum
		match_result = _regex_enum.search(line)
		if match_result:
			var enum_name : String = match_result.get_string(1)
			_known_enums[enum_name] = file_path
			# Extract enum values from the line (and subsequent lines if multi-line)
			_parse_enum_values(enum_name, line, lines, line_idx)
			continue

		# func (check return type too)
		match_result = _regex_func.search(line)
		if match_result:
			var method_name : String = match_result.get_string(1)
			methods.append(method_name)
			# Track return type for this method
			var return_match : RegExMatch = _regex_return_type.search(line)
			if return_match:
				var return_type : String = return_match.get_string(1)
				if !return_types.has(method_name):
					return_types[method_name] = return_type

			# Check typed parameters
			var func_start := line.find("(")
			var func_end := line.rfind(")")
			if func_start >= 0 and func_end > func_start:
				var params_str := line.substr(func_start + 1, func_end - func_start - 1)
				var param_matches := _regex_typed_param.search_all(params_str)
				for param_match in param_matches:
					typed_vars.append({
						"name": param_match.get_string(1),
						"type": param_match.get_string(2),
						"line": line_idx
					})
			continue

		# typed var (must check before plain var)
		match_result = _regex_typed_var.search(line)
		if match_result:
			properties.append(match_result.get_string(1))
			typed_vars.append({
				"name": match_result.get_string(1),
				"type": match_result.get_string(2),
				"line": line_idx
			})
			continue

		# plain var — check for inferred type from method call
		match_result = _regex_var.search(line)
		if match_result:
			var var_name : String = match_result.get_string(1)
			properties.append(var_name)
			# Check if assigned from a method call: var x := method() or var x = method()
			var inferred_match : RegExMatch = _regex_inferred_var.search(line)
			if inferred_match:
				var called_method : String = inferred_match.get_string(2)
				typed_vars.append({
					"name": var_name,
					"type": "__infer__:" + called_method,
					"line": line_idx
				})
			else:
				# Check if assigned from another variable: var x := other_var
				var assign_match : RegExMatch = _regex_var_assignment.search(line)
				if assign_match:
					var source_var : String = assign_match.get_string(2)
					typed_vars.append({
						"name": var_name,
						"type": "__infer_var__:" + source_var,
						"line": line_idx
					})
			continue

		# for loop typed var
		match_result = _regex_for_typed.search(lines[line_idx])  # Use original line for indentation
		if match_result:
			typed_vars.append({
				"name": match_result.get_string(1),
				"type": match_result.get_string(2),
				"line": line_idx
			})
			continue

	# Register class
	var resolved_name := class_name_found if not class_name_found.is_empty() else file_path.get_file().get_basename()

	_file_to_class[file_path] = resolved_name
	if not class_name_found.is_empty():
		_class_to_file[class_name_found] = file_path

	if not extends_found.is_empty():
		_inheritance[resolved_name] = extends_found

	_class_members[resolved_name] = {
		"methods": methods,
		"properties": properties,
		"signals": signals_list
	}

	if not return_types.is_empty():
		_method_return_types[resolved_name] = return_types

	# Resolve inferred types from method calls first
	for entry in typed_vars:
		var entry_type : String = entry["type"]
		if entry_type.begins_with("__infer__:"):
			var called_method : String = entry_type.substr(10)
			var resolved_type := _resolve_method_return_type(resolved_name, extends_found, called_method, return_types)
			if !resolved_type.is_empty():
				entry["type"] = resolved_type
			else:
				entry["type"] = ""

	# Then resolve variable-to-variable assignments (may chain from method inferences)
	for entry in typed_vars:
		var entry_type : String = entry["type"]
		if entry_type.begins_with("__infer_var__:"):
			var source_var : String = entry_type.substr(14)
			var resolved_type := ""
			# Look up source variable's type in already-resolved typed_vars
			for other_entry in typed_vars:
				if other_entry["name"] == source_var and other_entry["line"] <= entry["line"]:
					if !other_entry["type"].begins_with("__infer"):
						resolved_type = other_entry["type"]
			entry["type"] = resolved_type

	# Remove entries with empty types (unresolved inferences)
	var clean_vars : Array[Dictionary] = []
	for entry in typed_vars:
		if !entry["type"].is_empty():
			clean_vars.append(entry)

	if not clean_vars.is_empty():
		_file_typed_vars[file_path] = clean_vars


func _class_defines_symbol(class_name_to_check: String, symbol: String) -> bool:
	if _class_members.has(class_name_to_check):
		var members : Dictionary = _class_members[class_name_to_check]
		if symbol in members["methods"]:
			return true
		if symbol in members["properties"]:
			return true
		if symbol in members["signals"]:
			return true

	# Check built-in
	if ClassDB.class_exists(class_name_to_check):
		if ClassDB.class_has_method(class_name_to_check, symbol):
			return true
		if ClassDB.class_has_signal(class_name_to_check, symbol):
			return true

	return false


func resolve_method_return_type_for_class(class_name_ref: String, method_name: String) -> String:
	# Public method to look up a method's return type on a specific class
	if not _is_built:
		build_type_map()
	# Check custom classes
	if _method_return_types.has(class_name_ref):
		if _method_return_types[class_name_ref].has(method_name):
			return _method_return_types[class_name_ref][method_name]
	# Walk inheritance
	var parent : String = _get_parent_class(class_name_ref)
	var visited : Dictionary = {}
	while !parent.is_empty() and !visited.has(parent):
		visited[parent] = true
		if _method_return_types.has(parent):
			if _method_return_types[parent].has(method_name):
				return _method_return_types[parent][method_name]
		if ClassDB.class_exists(parent):
			if ClassDB.class_has_method(parent, method_name):
				return _get_classdb_method_return_type(parent, method_name)
			parent = ClassDB.get_parent_class(parent)
		else:
			parent = _get_parent_class(parent)
	# Check ClassDB directly
	if ClassDB.class_exists(class_name_ref) and ClassDB.class_has_method(class_name_ref, method_name):
		return _get_classdb_method_return_type(class_name_ref, method_name)
	return ""


func _resolve_method_return_type(current_class: String, extends_class: String, method_name: String, local_return_types: Dictionary) -> String:
	# Check local methods first
	if local_return_types.has(method_name):
		return local_return_types[method_name]
	# Check already-parsed classes in the inheritance chain
	if _method_return_types.has(current_class):
		if _method_return_types[current_class].has(method_name):
			return _method_return_types[current_class][method_name]
	# Walk up inheritance
	var parent := extends_class
	var visited : Dictionary = {}
	while !parent.is_empty() and !visited.has(parent):
		visited[parent] = true
		if _method_return_types.has(parent):
			if _method_return_types[parent].has(method_name):
				return _method_return_types[parent][method_name]
		# Check ClassDB for built-in method return types
		if ClassDB.class_exists(parent):
			if ClassDB.class_has_method(parent, method_name):
				var resolved_return_type : String = _get_classdb_method_return_type(parent, method_name)
				if !resolved_return_type.is_empty():
					return resolved_return_type
			parent = ClassDB.get_parent_class(parent)
		else:
			parent = _get_parent_class(parent)
	return ""

func _get_classdb_method_return_type(class_name_to_check: String, method_name: String) -> String:
	# Get return type from ClassDB method list
	var method_list : Array[Dictionary] = ClassDB.class_get_method_list(class_name_to_check)
	for method_info in method_list:
		if method_info["name"] == method_name:
			var return_info : Dictionary = method_info.get("return", {})
			var type_id : int = return_info.get("type", 0)
			if type_id == TYPE_OBJECT:
				var type_class : String = return_info.get("class_name", "")
				if !type_class.is_empty():
					return type_class
			elif type_id > 0:
				return type_string(type_id)
	return ""


func get_enum_for_value(value_name: String) -> String:
	# Returns the enum name that contains this value, or empty if not an enum value.
	if _enum_values.has(value_name):
		return _enum_values[value_name]
	return ""

func get_qualified_enum_name(value_name: String) -> String:
	# Returns "EnumName.VALUE" if the value belongs to a known enum.
	var enum_name := get_enum_for_value(value_name)
	if !enum_name.is_empty():
		return enum_name + "." + value_name
	return ""

func _parse_enum_values(enum_name: String, first_line: String, all_lines: PackedStringArray, start_idx: int) -> void:
	# Collect the full enum body (may span multiple lines)
	var body := ""
	var brace_start := first_line.find("{")
	if brace_start < 0:
		return
	body = first_line.substr(brace_start + 1)
	
	# If closing brace is on the same line
	if "}" in body:
		body = body.substr(0, body.find("}"))
	else:
		# Multi-line enum: read until closing brace
		var idx := start_idx + 1
		while idx < all_lines.size():
			var next_line : String = all_lines[idx]
			if "}" in next_line:
				body += " " + next_line.substr(0, next_line.find("}"))
				break
			body += " " + next_line
			idx += 1
	
	# Parse comma-separated values (handle "VALUE = 0" assignments)
	var parts := body.split(",")
	for part in parts:
		var value_name := part.strip_edges()
		# Remove assignment (e.g. "UP = 0")
		if "=" in value_name:
			value_name = value_name.substr(0, value_name.find("=")).strip_edges()
		if !value_name.is_empty() and value_name.is_valid_identifier():
			_enum_values[value_name] = enum_name


func get_parent_class(class_name_to_check: String) -> String:
	return _get_parent_class(class_name_to_check)

func _get_parent_class(class_name_to_check: String) -> String:
	if _inheritance.has(class_name_to_check):
		return _inheritance[class_name_to_check]

	if ClassDB.class_exists(class_name_to_check):
		var parent := ClassDB.get_parent_class(class_name_to_check)
		return parent

	return ""
