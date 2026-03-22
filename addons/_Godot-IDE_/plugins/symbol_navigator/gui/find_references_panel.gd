@tool
extends Control
# =============================================================================
# Symbol Navigator - Find References Panel
# Author: kyros
# Bottom panel UI for displaying symbol references with navigation and code preview
# =============================================================================	

@export var search_bar : LineEdit = null
@export var results_tree : Tree = null
@export var status_label : Label = null
@export var search_button : Button = null
@export var clear_button : Button = null
@export var code_header : Label = null
@export var code_display : RichTextLabel = null
@export var case_sensitive_check : CheckBox = null
@export var match_mode_option : OptionButton = null
@export var exclude_dirs_button : Button = null
@export var highlight_style_option : OptionButton = null
@export var check_types_check : CheckBox = null
@export var origin_file_bar : LineEdit = null
@export var annotate_check : CheckBox = null

enum MatchMode {
	WORD_BOUNDARY,    # Word boundary matching (default)
	EXACT,           # Hole line exact match
	STARTS_WITH,     # Start matching
	CONTAINS,        # Include match
	ENDS_WITH        # end match
}

var _current_symbol : String = ""
var _search_results : Array[Dictionary] = []
var _case_sensitive : bool = false
var _match_mode : MatchMode = MatchMode.WORD_BOUNDARY
var _excluded_directories : Array[String] = []
var _highlight_style : String = "dots"
var _highlight_prefix : String = "·"
var _highlight_suffix : String = "·"
var _check_types : bool = false
var _type_resolver = null
var _type_filter = null
var _annotate : bool = true
var _is_type_name_search : bool = false

# Reference classification icons
const ICON_METHOD := preload("res://addons/_Godot-IDE_/shared_resources/MemberMethod.svg")
const ICON_STATIC := preload("res://addons/_Godot-IDE_/shared_resources/static.svg")
const ICON_SIGNAL := preload("res://addons/_Godot-IDE_/shared_resources/MemberSignal.svg")
const ICON_PROPERTY := preload("res://addons/_Godot-IDE_/shared_resources/MemberProperty.svg")
const ICON_CONSTANT := preload("res://addons/_Godot-IDE_/shared_resources/MemberConstant.svg")
const ICON_ANNOTATION := preload("res://addons/_Godot-IDE_/shared_resources/MemberAnnotation.svg")
const ICON_OVERRIDE := preload("res://addons/_Godot-IDE_/shared_resources/MethodOverride.svg")
const TYPE_RESOLVER := preload("res://addons/_Godot-IDE_/plugins/symbol_navigator/type_resolver.gd")
const TYPE_FILTER := preload("res://addons/_Godot-IDE_/plugins/symbol_navigator/type_filter.gd")

func _ready() -> void:
	# Initialize components and connections
	_ensure_components_initialized()
	
	# Apply editor theme for integration
	var editor_control : Control = EditorInterface.get_base_control()
	if editor_control:
		var theme = editor_control.get_theme()
		if theme:
			set_theme(theme)
	
	# Connect UI signals
	if search_button:
		search_button.pressed.connect(_on_search_pressed)
	if clear_button:
		clear_button.pressed.connect(_on_clear_pressed)
	if search_bar:
		search_bar.text_submitted.connect(_on_search_submitted)
		search_bar.text_changed.connect(_on_search_text_changed)
	if results_tree:
		results_tree.item_activated.connect(_on_item_activated)
		results_tree.item_selected.connect(_on_item_selected)
	if case_sensitive_check:
		case_sensitive_check.toggled.connect(_on_case_sensitive_toggled)
	if match_mode_option:
		match_mode_option.item_selected.connect(_on_match_mode_changed)
		_setup_match_mode_options()
	if exclude_dirs_button:
		exclude_dirs_button.pressed.connect(_on_exclude_dirs_pressed)
	if highlight_style_option:
		highlight_style_option.item_selected.connect(_on_highlight_style_changed)
		_setup_highlight_style_options()
	if check_types_check:
		check_types_check.toggled.connect(_on_check_types_toggled)
	if annotate_check:
		annotate_check.toggled.connect(_on_annotate_toggled)
	
	# Auto-populate origin file with current script
	_update_origin_file()
	
	# Configure tree columns
	if results_tree:
		results_tree.set_column_titles_visible(true)
		results_tree.set_column_title(0, "File / Reference")
		results_tree.set_column_title(1, "Line")
		results_tree.columns = 2
		results_tree.set_column_expand_ratio(0, 3.0)
		results_tree.set_column_expand_ratio(1, 1.0)
	
	# Initialize UI state
	_update_results_info("Enter a symbol to search")
	_clear_code_display()
	
	# Load saved configuration
	_load_configuration()

func _load_configuration() -> void:
	"""Load saved configuration settings"""
	# Load case sensitivity setting
	var saved_case_sensitive = IDE.get_config("symbol_navigator", "case_sensitive") #if not exist config, return a null
	if saved_case_sensitive is bool:
		_case_sensitive = saved_case_sensitive
	if case_sensitive_check:
		case_sensitive_check.set_pressed_no_signal(_case_sensitive)
	
	# Load match mode setting
	var saved_match_mode = IDE.get_config("symbol_navigator", "match_mode")
	if null != saved_match_mode:
		_match_mode = saved_match_mode as MatchMode
		if match_mode_option:
			match_mode_option.select(saved_match_mode)
	
	# Load excluded directories
	var saved_excluded_dirs = IDE.get_config("symbol_navigator", "excluded_directories")
	if null != saved_excluded_dirs:
		_excluded_directories = saved_excluded_dirs
	
	# Load highlight style setting
	var saved_highlight_style = IDE.get_config("symbol_navigator", "highlight_style")
	_highlight_style = saved_highlight_style if saved_highlight_style else "dots"
	_update_highlight_markers()
	if highlight_style_option:
		highlight_style_option.select(_get_style_index(_highlight_style))
	
	# Load check types setting
	var saved_check_types = IDE.get_config("symbol_navigator", "check_types")
	if saved_check_types is bool:
		_check_types = saved_check_types

	if check_types_check:
		check_types_check.set_pressed_no_signal(_check_types)
	
	var saved_annotate = IDE.get_config("symbol_navigator", "annotate")
	if saved_annotate is bool:
		_annotate = saved_annotate

	if annotate_check:
		annotate_check.set_pressed_no_signal(_annotate)

func _ensure_components_initialized() -> void:
	"""Ensure all exported components are properly initialized"""
	if not search_bar:
		search_bar = _find_component_robust("SearchBar", LineEdit)
	if not results_tree:
		results_tree = _find_component_robust("ResultsTree", Tree)
	if not status_label:
		status_label = _find_component_robust("StatusLabel", Label)
	if not search_button:
		search_button = _find_component_robust("SearchButton", Button)
	if not clear_button:
		clear_button = _find_component_robust("ClearButton", Button)
	if not code_header:
		code_header = _find_component_robust("CodeHeader", Label)
	if not code_display:
		code_display = _find_component_robust("CodeDisplay", TextEdit)
	if not case_sensitive_check:
		case_sensitive_check = _find_component_robust("CaseSensitiveCheck", CheckBox)
	if not match_mode_option:
		match_mode_option = _find_component_robust("MatchModeOption", OptionButton)
	if not exclude_dirs_button:
		exclude_dirs_button = _find_component_robust("ExcludeDirsButton", Button)
	if not highlight_style_option:
		highlight_style_option = _find_component_robust("HighlightStyleOption", OptionButton)
	if not check_types_check:
		check_types_check = _find_component_robust("CheckTypesCheck", CheckBox)
	
	# Only log if critical components are missing
	var missing_components = []
	if not search_bar: missing_components.append("search_bar")
	if not results_tree: missing_components.append("results_tree")
	if not status_label: missing_components.append("status_label")
	
	if not missing_components.is_empty():
		print("Error: Missing critical components: %s" % ", ".join(missing_components))


func _find_component_robust(component_name: String, component_type) -> Node:
	"""Robust component finder using multiple strategies"""
	var found_component: Node = null
	
	# Strategy 1: Direct NodePath lookup
	var expected_paths = _get_expected_paths(component_name)
	for path in expected_paths:
		found_component = get_node_or_null(path)
		if found_component and _is_correct_type(found_component, component_type):
			return found_component
	
	# Strategy 2: find_child() search
	found_component = find_child(component_name, true, false)
	if found_component and _is_correct_type(found_component, component_type):
		return found_component
	
	# Strategy 3: Recursive search by type and name
	found_component = _recursive_find_by_type_and_name(self, component_type, component_name)
	if found_component:
		return found_component
	
	# Strategy 4: Recursive search by type only (first match)
	found_component = _recursive_find_by_type(self, component_type)
	if found_component:
		return found_component
	
	# Strategy 5: Partial name matching
	found_component = _recursive_find_by_partial_name(self, component_name.to_lower())
	if found_component and _is_correct_type(found_component, component_type):
		return found_component
	
	return null

func _is_correct_type(node: Node, expected_type) -> bool:
	"""Check if a node is of the expected type"""
	# Use multiple type checking methods for robustness
	if expected_type == LineEdit:
		return node is LineEdit
	elif expected_type == Tree:
		return node is Tree
	elif expected_type == Label:
		return node is Label
	elif expected_type == Button:
		return node is Button
	elif expected_type == TextEdit:
		return node is TextEdit
	elif expected_type == CheckBox:
		return node is CheckBox
	elif expected_type == OptionButton:
		return node is OptionButton
	elif expected_type == RichTextLabel:
		return node is RichTextLabel
	else:
		# Fallback to class name comparison
		return node.get_class() == str(expected_type).get_slice(":", 0)

func _get_expected_paths(component_name: String) -> Array[String]:
	"""Get all possible paths for a component"""
	var paths: Array[String] = []
	
	# Add the standard expected paths
	match component_name:
		"SearchBar":
			paths.append("MainContainer/SearchSection/SearchBar")
		"ResultsTree":
			paths.append("MainContainer/MainContent/LeftPanel/ResultsTree")
		"StatusLabel":
			paths.append("MainContainer/StatusSection/StatusLabel")
		"SearchButton":
			paths.append("MainContainer/SearchSection/SearchButton")
		"ClearButton":
			paths.append("MainContainer/StatusSection/ClearButton")
		"CodeHeader":
			paths.append("MainContainer/MainContent/RightPanel/CodeHeader")
		"CodeDisplay":
			paths.append("MainContainer/MainContent/RightPanel/CodeDisplay")
		"CaseSensitiveCheck":
			paths.append("MainContainer/SearchSection/CaseSensitiveCheck")
		"MatchModeOption":
			paths.append("MainContainer/SearchSection/MatchModeOption")
		"ExcludeDirsButton":
			paths.append("MainContainer/SearchSection/ExcludeDirsButton")
		"HighlightStyleOption":
			paths.append("MainContainer/SearchSection/HighlightStyleOption")
	
	return paths

func _recursive_find_by_type_and_name(node: Node, target_type, target_name: String) -> Node:
	"""Recursively search for a node of the specified type and name"""
	if _is_correct_type(node, target_type) and target_name.to_lower() in node.name.to_lower():
		return node
	
	for child in node.get_children():
		var result = _recursive_find_by_type_and_name(child, target_type, target_name)
		if result:
			return result
	
	return null

func _recursive_find_by_type(node: Node, target_type) -> Node:
	"""Recursively search for a node of the specified type"""
	if _is_correct_type(node, target_type):
		return node
	
	for child in node.get_children():
		var result = _recursive_find_by_type(child, target_type)
		if result:
			return result
	
	return null

func _recursive_find_by_partial_name(node: Node, partial_name: String) -> Node:
	"""Recursively search for a node with a name containing the partial string"""
	if partial_name in node.name.to_lower():
		return node
	
	for child in node.get_children():
		var result = _recursive_find_by_partial_name(child, partial_name)
		if result:
			return result
	
	return null

func search_symbol(symbol: String) -> void:
	"""Start a search for the given symbol and display results"""
	_current_symbol = symbol
	if search_bar:
		search_bar.text = symbol
	
	_update_origin_file()
	
	# Ensure components are ready before search
	_ensure_components_initialized()
	
	_perform_search()

func _on_search_pressed() -> void:
	if search_bar:
		_current_symbol = search_bar.text.strip_edges()
	_perform_search()

func _on_search_submitted(text: String) -> void:
	_current_symbol = text.strip_edges()
	_perform_search()

func _on_search_text_changed(text: String) -> void:
	# Enable/disable search button based on input
	if search_button:
		search_button.disabled = text.strip_edges().is_empty()

func _on_clear_pressed() -> void:
	_clear_results()
	if search_bar:
		search_bar.clear()
		search_bar.grab_focus()
	if origin_file_bar:
		origin_file_bar.clear()
	_update_status("Cleared")
	_update_results_info("Enter a symbol to search")

func _on_case_sensitive_toggled(pressed: bool) -> void:
	_case_sensitive = pressed
	# Save setting
	IDE.set_config("symbol_navigator", "case_sensitive", _case_sensitive)
	# Automatically re-search if we have a current symbol
	if not _current_symbol.is_empty():
		_perform_search()

func _on_match_mode_changed(index: int) -> void:
	_match_mode = index as MatchMode
	# Save setting
	IDE.set_config("symbol_navigator", "match_mode", _match_mode)
	# Automatically re-search if we have a current symbol
	if not _current_symbol.is_empty():
		_perform_search()

func _on_highlight_style_changed(index: int) -> void:
	"""Handle highlight style option change"""
	var style_names = ["dots", "brackets", "arrows", "quotes", "squares", "circles"]
	_highlight_style = style_names[index]
	_update_highlight_markers()
	# Save setting
	IDE.set_config("symbol_navigator", "highlight_style", _highlight_style)
	# Automatically re-search if we have a current symbol
	if not _current_symbol.is_empty():
		_perform_search()

func _update_highlight_markers() -> void:
	"""Update highlight prefix and suffix based on current style"""
	match _highlight_style:
		"dots":
			_highlight_prefix = "·"
			_highlight_suffix = "·"
		"brackets":
			_highlight_prefix = "("
			_highlight_suffix = ")"
		"arrows":
			_highlight_prefix = "→"
			_highlight_suffix = "←"
		"quotes":
			_highlight_prefix = "「"
			_highlight_suffix = "」"
		"squares":
			_highlight_prefix = "▪"
			_highlight_suffix = "▪"
		"circles":
			_highlight_prefix = "○"
			_highlight_suffix = "○"
		_:
			_highlight_prefix = "·"
			_highlight_suffix = "·"

func _get_style_index(style_name: String) -> int:
	"""Get the index of a style name in the options"""
	var style_names = ["dots", "brackets", "arrows", "quotes", "squares", "circles"]
	var index = style_names.find(style_name)
	return index if index != -1 else 0

func _setup_match_mode_options() -> void:
	if not match_mode_option:
		return
	
	match_mode_option.clear()
	match_mode_option.add_item("Word Boundary")
	match_mode_option.add_item("Exact Match")
	match_mode_option.add_item("Starts With")
	match_mode_option.add_item("Contains")
	match_mode_option.add_item("Ends With")
	match_mode_option.selected = _match_mode

func _setup_highlight_style_options() -> void:
	"""Setup the highlight style option button with available styles"""
	if not highlight_style_option:
		return
	
	highlight_style_option.clear()
	highlight_style_option.add_item("Dots (·symbol·)")
	highlight_style_option.add_item("Brackets ((symbol))")
	highlight_style_option.add_item("Arrows (→symbol←)")
	highlight_style_option.add_item("Quotes (「symbol」)")
	highlight_style_option.add_item("Squares (▪symbol▪)")
	highlight_style_option.add_item("Circles (○symbol○)")
	highlight_style_option.selected = _get_style_index(_highlight_style)

func _on_exclude_dirs_pressed() -> void:
	"""Show dialog to configure excluded directories"""
	_show_exclude_dirs_dialog()

func _show_exclude_dirs_dialog() -> void:
	"""Show dialog to configure excluded directories using dedicated scene"""
	# Load the exclude directories dialog scene
	var dialog_scene = load("res://addons/_Godot-IDE_/plugins/symbol_navigator/gui/exclude_dirs_dialog.tscn")
	if not dialog_scene:
		print("Error: Cannot load exclude_dirs_dialog.tscn")
		_show_exclude_dirs_dialog_fallback()
		return
	
	# Instantiate the dialog
	var dialog = dialog_scene.instantiate()
	if not dialog:
		print("Error: Cannot instantiate exclude_dirs_dialog")
		_show_exclude_dirs_dialog_fallback()
		return
	
	# Set current excluded directories
	dialog.set_excluded_directories(_excluded_directories)
	
	# Connect the save signal
	dialog.directories_saved.connect(_on_directories_saved)
	
	# Add to editor interface (better than current_scene for editor plugins)
	var editor_control = EditorInterface.get_base_control()
	if editor_control:
		editor_control.add_child(dialog)
	else:
		# Fallback to current scene
		get_tree().current_scene.add_child(dialog)
	
	# Show the dialog
	dialog.popup_centered()

func _on_directories_saved(directories: Array[String]) -> void:
	"""Handle directories saved from the exclude dialog"""
	_excluded_directories = directories.duplicate()
	
	# Save to configuration
	IDE.set_config("symbol_navigator", "excluded_directories", _excluded_directories)
	
	# Update status
	var count = _excluded_directories.size()
	_update_status("Updated excluded directories (%d configured)" % count)
	
	# Re-search if we have a current symbol
	if not _current_symbol.is_empty():
		_perform_search()

func _show_exclude_dirs_dialog_fallback() -> void:
	"""Fallback dialog implementation for when scene loading fails"""
	var dialog = AcceptDialog.new()
	dialog.title = "Configure Excluded Directories"
	dialog.size = Vector2i(400, 300)
	
	var vbox = VBoxContainer.new()
	dialog.add_child(vbox)
	
	var info_label = Label.new()
	info_label.text = "Enter directory names to exclude from search (one per line):"
	vbox.add_child(info_label)
	
	var text_edit = TextEdit.new()
	text_edit.text = "\n".join(_excluded_directories)
	text_edit.custom_minimum_size = Vector2(380, 200)
	vbox.add_child(text_edit)
	
	var button_container = HBoxContainer.new()
	vbox.add_child(button_container)
	
	var save_button = Button.new()
	save_button.text = "Save"
	button_container.add_child(save_button)
	
	var cancel_button = Button.new()
	cancel_button.text = "Cancel"
	button_container.add_child(cancel_button)
	
	# Add to editor interface (improved for editor plugins)
	var editor_control = EditorInterface.get_base_control()
	if editor_control:
		editor_control.add_child(dialog)
	else:
		get_tree().current_scene.add_child(dialog)
	
	# Connect signals
	save_button.pressed.connect(func():
		_save_excluded_directories_from_fallback(text_edit.text)
		dialog.queue_free()
	)
	cancel_button.pressed.connect(func():
		dialog.queue_free()
	)
	
	dialog.popup_centered()

func _save_excluded_directories_from_fallback(text: String) -> void:
	"""Save excluded directories from fallback dialog"""
	var directories: Array[String] = []
	var lines = text.split("\n")
	for line in lines:
		var trimmed = line.strip_edges()
		if not trimmed.is_empty():
			directories.append(trimmed)
	
	# Use the same handler as the main dialog
	_on_directories_saved(directories)

func _perform_search() -> void:
	if _current_symbol.is_empty():
		_update_status("Please enter a symbol to search")
		return
	
	_update_status("Searching for references...")
	_clear_results()
	_is_type_name_search = false
	
	# Perform the actual search
	_search_in_project()
	
	# Apply type filtering if enabled
	if _check_types and !_current_symbol.is_empty():
		_apply_type_filter()
	
	# Update UI and show results
	_display_results()
	var result_count = _search_results.size()
	if result_count > 0:
		# Log successful search
		print("Found %d references to '%s'" % [result_count, _current_symbol])
		_update_status("Found %d references to '%s'" % [result_count, _current_symbol])
	else:
		_update_status("No references found for '%s'" % _current_symbol)

func _clear_results() -> void:
	_search_results.clear()
	if results_tree:
		results_tree.clear()
	_clear_code_display()
	_update_results_info("0 references found")

func _search_in_project() -> void:
	var fs : EditorFileSystem = EditorInterface.get_resource_filesystem()
	if not fs:
		return
	
	var root_dir = fs.get_filesystem()
	if root_dir:
		_search_in_directory(root_dir)

func _search_in_directory(dir: EditorFileSystemDirectory) -> void:
	# Check if this directory should be excluded
	var dir_name = dir.get_name()
	if _should_exclude_directory(dir_name):
		return
	
	# Search in files
	for i in range(dir.get_file_count()):
		var file_path = dir.get_file_path(i)
		var file_type = dir.get_file_type(i)
		
		# Only search in script files
		if file_type == "GDScript" or file_path.ends_with(".gd"):
			_search_in_file(file_path)
	
	# Search in subdirectories
	for i in range(dir.get_subdir_count()):
		_search_in_directory(dir.get_subdir(i))

func _should_exclude_directory(dir_name: String) -> bool:
	"""Check if a directory should be excluded from search"""
	for excluded_dir in _excluded_directories:
		if dir_name == excluded_dir or dir_name.begins_with(excluded_dir + "/"):
			return true
	return false

func _search_in_file(file_path: String) -> void:
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file:
		print("Error: Cannot access file %s" % file_path.get_file())
		return
	
	var line_number = 1
	while not file.eof_reached():
		var line = file.get_line()
		var matches = _find_symbol_in_line(line, _current_symbol)
		
		for match_pos in matches:
			var result = {
				"file_path": file_path,
				"line_number": line_number,
				"line_content": line.strip_edges(),
				"column": match_pos
			}
			_search_results.append(result)
		
		line_number += 1
	
	file.close()

func _find_symbol_in_line(line: String, symbol: String) -> Array[int]:
	var matches: Array[int] = []
	
	# Skip lines that are likely false positives
	var trimmed_line = line.strip_edges()
	
	# Skip comments (but allow commented code for reference)
	if trimmed_line.begins_with("#") and not trimmed_line.contains("func "):
		return matches
	
	# Skip string literals (basic detection) - only for word boundary mode
	if _match_mode == MatchMode.WORD_BOUNDARY and _is_in_string_literal(line, symbol):
		return matches
	
	# Apply case sensitivity
	var search_line = line if _case_sensitive else line.to_lower()
	var search_symbol = symbol if _case_sensitive else symbol.to_lower()
	
	# Create regex pattern based on match mode
	var regex = RegEx.new()
	var pattern = _get_match_pattern(search_symbol)
	if regex.compile(pattern) != OK:
		return matches
	
	var results = regex.search_all(search_line)
	for result in results:
		var match_pos = result.get_start()
		
		# Skip matches inside string literals
		if _is_position_in_string(line, match_pos):
			continue
		
		# Additional context-aware filtering (only for word boundary mode)
		if _match_mode == MatchMode.WORD_BOUNDARY:
			if _is_valid_symbol_context(line, match_pos, symbol):
				matches.append(match_pos)
		else:
			matches.append(match_pos)
	
	return matches

func _get_match_pattern(symbol: String) -> String:
	var escaped_symbol = _escape_regex_string(symbol)
	
	match _match_mode:
		MatchMode.WORD_BOUNDARY:
			return "\\b" + escaped_symbol + "\\b"
		MatchMode.EXACT:
			return "^" + escaped_symbol + "$"
		MatchMode.STARTS_WITH:
			return "^" + escaped_symbol
		MatchMode.CONTAINS:
			return escaped_symbol
		MatchMode.ENDS_WITH:
			return escaped_symbol + "$"
		_:
			return "\\b" + escaped_symbol + "\\b"

# Check if symbol is inside a string literal
func _is_in_string_literal(line: String, symbol: String) -> bool:
	var in_string = false
	var in_triple_string = false
	var quote_char = ""
	
	# Simple string detection (not perfect but catches most cases)
	for i in range(line.length()):
		var char = line[i]
		
		# Handle triple quotes
		if i < line.length() - 2:
			var triple = line.substr(i, 3)
			if triple == '"""' or triple == "'''":
				if not in_string:
					in_triple_string = not in_triple_string
					quote_char = triple[0]
				continue
		
		# Handle single/double quotes
		if char == '"' or char == "'":
			if not in_triple_string:
				if not in_string:
					in_string = true
					quote_char = char
				elif char == quote_char:
					in_string = false
					quote_char = ""
	
	# If we find the symbol and we're currently in a string, it's probably a false positive
	return (in_string or in_triple_string) and symbol in line

func _is_position_in_string(line: String, position: int) -> bool:
	# Check if a specific character position is inside a string literal.
	var in_string := false
	var quote_char := ""
	for i in range(mini(position, line.length())):
		var current_char := line[i]
		if in_string:
			if current_char == quote_char and (i == 0 or line[i - 1] != "\\"):
				in_string = false
				quote_char = ""
		else:
			if current_char == '"' or current_char == "'":
				in_string = true
				quote_char = current_char
	return in_string

# Check if the symbol appears in a valid context
func _is_valid_symbol_context(line: String, position: int, symbol: String) -> bool:
	# Get context around the symbol
	var start = max(0, position - 10)
	var end = min(line.length(), position + symbol.length() + 10)
	var context = line.substr(start, end - start)
	
	# Skip if it's part of a longer identifier (additional safety)
	if position > 0:
		var prev_char = line[position - 1]
		if _is_identifier_char(prev_char):
			return false
	
	if position + symbol.length() < line.length():
		var next_char = line[position + symbol.length()]
		if _is_identifier_char(next_char):
			return false
	
	return true

func _is_identifier_char(char: String) -> bool:
	return char.is_valid_identifier() or char == "_"

# Escape special regex characters since Godot 4 doesn't have RegEx.escape()
func _escape_regex_string(text: String) -> String:
	var escaped = text
	# Order matters - escape backslash first
	escaped = escaped.replace("\\", "\\\\")
	escaped = escaped.replace(".", "\\.")
	escaped = escaped.replace("^", "\\^")
	escaped = escaped.replace("$", "\\$")
	escaped = escaped.replace("*", "\\*")
	escaped = escaped.replace("+", "\\+")
	escaped = escaped.replace("?", "\\?")
	escaped = escaped.replace("(", "\\(")
	escaped = escaped.replace(")", "\\)")
	escaped = escaped.replace("[", "\\[")
	escaped = escaped.replace("]", "\\]")
	escaped = escaped.replace("{", "\\{")
	escaped = escaped.replace("}", "\\}")
	escaped = escaped.replace("|", "\\|")
	return escaped

func _display_results() -> void:
	# Ensure components are initialized
	if not results_tree:
		_ensure_components_initialized()
	
	if not results_tree:
		print("Error: results_tree component not found")
		_display_results_fallback()
		return
	
	# Clear the tree and code display
	results_tree.clear()
	_clear_code_display()
	
	if _search_results.is_empty():
		_update_results_info("No references found")
		return
	
	# Create root item (hidden)
	var root = results_tree.create_item()
	var file_groups = {}
	
	# Group results by file
	for result in _search_results:
		var file_path = result["file_path"]
		if not file_groups.has(file_path):
			file_groups[file_path] = []
		file_groups[file_path].append(result)
	
	# Update results info
	var total_files = file_groups.size()
	var total_refs = _search_results.size()
	_update_results_info("%d references in %d files" % [total_refs, total_files])
	
	# Create tree structure for navigation
	var origin_file := _get_origin_file()
	var origin_class := _get_class_name_for_file(origin_file) if !origin_file.is_empty() else ""
	
	for file_path in file_groups.keys():
		var file_item = root.create_child()
		var file_name = file_path.get_file()
		var reference_count = file_groups[file_path].size()
		
		# Determine file's class relationship to origin
		var file_class := _get_class_name_for_file(file_path)
		var file_extends := _get_extends_for_file(file_path)
		var relationship := ""
		if _annotate:
			if file_path == origin_file:
				relationship = " [origin]"
			elif !origin_class.is_empty():
				if !file_class.is_empty() and _is_parent_class(file_class, origin_class):
					relationship = " [parent]"
				elif !file_class.is_empty() and _is_parent_class(origin_class, file_class):
					relationship = " [inherited]"
				elif !file_class.is_empty() and _is_sibling_class(file_class, origin_class):
					relationship = " [sibling]"
				elif file_class.is_empty() and !file_extends.is_empty():
					if _extends_chain_contains(file_path, origin_class):
						relationship = " [parent]"
		
		# File header in navigation tree
		file_item.set_text(0, "📁 %s (%d)%s" % [file_name, reference_count, relationship])
		file_item.set_text(1, "")
		file_item.set_metadata(0, {"type": "file", "path": file_path})
		
		# File item styling
		file_item.set_selectable(0, false)
		if relationship == " [parent]":
			file_item.set_custom_color(0, Color(0.6, 0.8, 1.0))
		elif relationship == " [inherited]":
			file_item.set_custom_color(0, Color(0.6, 1.0, 0.8))
		elif relationship == " [sibling]":
			file_item.set_custom_color(0, Color(0.9, 0.7, 1.0))
		elif relationship == " [origin]":
			file_item.set_custom_color(0, Color(1.0, 0.9, 0.6))
		else:
			file_item.set_custom_color(0, Color(0.8, 0.9, 1.0))
		file_item.set_collapsed(false)
		
		# Add individual references
		for result in file_groups[file_path]:
			var ref_item = file_item.create_child()
			var line_content = result.get("line_content", "")
			var truncated_content = _truncate_line_content(line_content, 80)
			var highlighted_content = _highlight_symbol_with_text_markers(truncated_content, _current_symbol)
			
			var ref_tag := ""
			if _annotate:
				ref_tag = _classify_reference(line_content, _current_symbol)
			
			ref_item.set_text(0, "  → Line %d: %s" % [result["line_number"], highlighted_content])
			ref_item.set_text(1, str(result["line_number"]))
			ref_item.set_metadata(0, result)
			
			# Set icon based on classification
			if _annotate and !ref_tag.is_empty():
				var icon : Texture = _get_classification_icon(ref_tag)
				if icon:
					ref_item.set_icon(0, icon)
			
			# Reference item styling based on classification
			if _annotate:
				ref_item.set_custom_color(0, _get_classification_color(ref_tag))
			else:
				ref_item.set_custom_color(0, Color(0.9, 0.9, 0.9))
			ref_item.set_custom_color(1, Color(0.8, 0.8, 0.6))
	
	# Force tree update
	results_tree.queue_redraw()

func _clear_code_display() -> void:
	"""Clear the code display area"""
	if code_header:
		code_header.text = "Select a reference to view code"
	if code_display:
		code_display.text = ""
		#Change to set if property placeholder_text not exist Godot 4.4.1
		code_display.set(&"placeholder_text", "Code content will appear here...")

func _update_results_info(info_text: String) -> void:
	"""Update the results info label in the left panel"""
	# Ensure components are initialized first
	if not results_tree:
		_ensure_components_initialized()
	
	# Method 1: Try using the direct NodePath first
	var results_info_label = get_node_or_null("MainContainer/MainContent/LeftPanel/ResultsInfo")
	if results_info_label and results_info_label is Label:
		results_info_label.text = info_text
		return
	
	# Method 2: Try using parent-child relationship
	if results_tree and results_tree.get_parent():
		var left_panel = results_tree.get_parent()
		
		# Try to find ResultsInfo by searching through children
		for i in range(left_panel.get_child_count()):
			var child = left_panel.get_child(i)
			if child.name == "ResultsInfo" and child is Label:
				child.text = info_text
				return
		
		# Log error only if all methods fail
		print("Error: ResultsInfo label not found in UI structure")

func _update_code_display(result: Dictionary) -> void:
	"""Update the right panel with code content for the selected reference"""
	if not result.has("file_path") or not result.has("line_number"):
		return
	
	var file_path = result["file_path"]
	var line_number = result["line_number"]
	var column = result.get("column", 0)
	var file_name = file_path.get_file()
	
	# Update header
	if code_header:
		code_header.text = "%s:%d" % [file_name, line_number]
	
	# Load and display file content with color highlighting
	if code_display:
		var file_content = _load_file_content(file_path)
		if not file_content.is_empty():
			# Show context around the line with BBCode highlighting
			var context_content = _get_context_content_with_highlighting(file_content, line_number, column, 5)
			code_display.text = context_content
			
			# Enable BBCode parsing for color highlighting
			code_display.bbcode_enabled = true

func _load_file_content(file_path: String) -> String:
	"""Load the content of a file"""
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file:
		print("Error: Cannot load file content for %s" % file_path.get_file())
		return ""
	var content = file.get_as_text()
	file.close()
	return content

func _get_context_content_with_highlighting(file_content: String, target_line: int, target_column: int, context_lines: int) -> String:
	"""Get file content with context around the target line, with BBCode color highlighting"""
	var lines = file_content.split("\n")
	var start_line = max(0, target_line - context_lines - 1)
	var end_line = min(lines.size() - 1, target_line + context_lines - 1)
	
	var context_lines_array = []
	for i in range(start_line, end_line + 1):
		var line_content = lines[i]
		var line_num = i + 1
		
		# Add line number prefix
		var prefix = "%3d: " % line_num
		var formatted_line = prefix + line_content
		
		# Apply syntax highlighting to the target line
		if line_num == target_line:
			formatted_line = prefix + _highlight_symbol_with_bbcode(line_content, _current_symbol)
			# Use different background color for target line
			formatted_line = "[bgcolor=#2d2d30]" + formatted_line + "[/bgcolor]"
		
		context_lines_array.append(formatted_line)
	
	return "\n".join(context_lines_array)

# Keep the old function for backward compatibility (if needed elsewhere)
func _get_context_content(file_content: String, target_line: int, context_lines: int) -> String:
	"""Get file content with context around the target line, with highlighting"""
	var lines = file_content.split("\n")
	var start_line = max(0, target_line - context_lines - 1)
	var end_line = min(lines.size() - 1, target_line + context_lines - 1)
	
	var context_lines_array = []
	for i in range(start_line, end_line + 1):
		var line_content = lines[i]
		var line_num = i + 1
		
		# Add line number prefix and highlight target line
		var prefix = "%3d: " % line_num
		if line_num == target_line:
			# Highlight the target line and symbol
			line_content = _highlight_symbol_in_line(line_content, _current_symbol)
			prefix = "►%3d: " % line_num
		else:
			prefix = " %3d: " % line_num
		
		context_lines_array.append(prefix + line_content)
	
	return "\n".join(context_lines_array)

func _truncate_line_content(line: String, max_length: int) -> String:
	"""Truncate line content if it's too long, preserving meaningful code"""
	if line.length() <= max_length:
		return line
	
	# Try to show the beginning and add ellipsis
	var truncated = line.substr(0, max_length - 3)
	return truncated + "..."

func _highlight_symbol_with_text_markers(line: String, symbol: String) -> String:
	"""Highlight symbol in a line of code using simple text markers for Tree display"""
	if symbol.is_empty():
		return line
	
	# Apply case sensitivity for the display
	var search_line = line if _case_sensitive else line.to_lower()
	var search_symbol = symbol if _case_sensitive else symbol.to_lower()
	
	# Create regex pattern based on match mode
	var regex = RegEx.new()
	var pattern = _get_match_pattern(search_symbol)
	if regex.compile(pattern) != OK:
		return line
	
	# Apply highlighting using simple text markers
	var highlighted = line
	var results = regex.search_all(search_line)
	
	# Apply highlights from right to left to preserve positions
	results.reverse()
	for result in results:
		var start_pos = result.get_start()
		var end_pos = result.get_end()
		var match_text = line.substr(start_pos, end_pos - start_pos)
		
		# Create highlighted version with configurable text markers
		var highlight = "%s%s%s" % [_highlight_prefix, match_text, _highlight_suffix]
		
		highlighted = highlighted.substr(0, start_pos) + highlight + highlighted.substr(end_pos)
	
	return highlighted

func _highlight_symbol_with_bbcode(line: String, symbol: String) -> String:
	"""Highlight symbol in a line of code using BBCode formatting"""
	if symbol.is_empty():
		return line
	
	# Apply case sensitivity for the display
	var search_line = line if _case_sensitive else line.to_lower()
	var search_symbol = symbol if _case_sensitive else symbol.to_lower()
	
	# Create regex pattern based on match mode
	var regex = RegEx.new()
	var pattern = _get_match_pattern(search_symbol)
	if regex.compile(pattern) != OK:
		return line
	
	# Apply highlighting using BBCode
	var highlighted = line
	var results = regex.search_all(search_line)
	
	# Apply highlights from right to left to preserve positions
	results.reverse()
	for result in results:
		var start_pos = result.get_start()
		var end_pos = result.get_end()
		var match_text = line.substr(start_pos, end_pos - start_pos)
		
		# Create highlighted version with yellow background and bold text
		var highlight = "[bgcolor=yellow][color=black][b]%s[/b][/color][/bgcolor]" % match_text
		
		highlighted = highlighted.substr(0, start_pos) + highlight + highlighted.substr(end_pos)
	
	return highlighted

func _highlight_symbol_in_line(line: String, symbol: String) -> String:
	"""Highlight symbol in a line of code (legacy version with symbols)"""
	if symbol.is_empty():
		return line
	
	# Use word boundary matching for better accuracy
	var regex = RegEx.new()
	var pattern = "\\b" + _escape_regex_string(symbol) + "\\b"
	if regex.compile(pattern) != OK:
		return ""
	
	var highlighted = regex.sub(line, "%s%s%s" % [_highlight_prefix, symbol, _highlight_suffix], true)
	return highlighted

func _on_check_types_toggled(pressed: bool) -> void:
	_check_types = pressed
	IDE.set_config("symbol_navigator", "check_types", _check_types)
	if not _current_symbol.is_empty():
		_perform_search()

func _on_annotate_toggled(pressed: bool) -> void:
	_annotate = pressed
	IDE.set_config("symbol_navigator", "annotate", _annotate)
	if not _current_symbol.is_empty():
		_perform_search()

func _update_origin_file() -> void:
	var script_editor := EditorInterface.get_script_editor()
	if script_editor:
		var current_script := script_editor.get_current_script()
		if current_script and origin_file_bar:
			# Show class_name if available, otherwise show file path
			if current_script is GDScript:
				var source : String = current_script.source_code
				var regex := RegEx.new()
				regex.compile("^class_name\\s+(\\w+)")
				var result := regex.search(source)
				if result:
					origin_file_bar.text = result.get_string(1)
					return
			origin_file_bar.text = current_script.resource_path

func _get_origin_file() -> String:
	if origin_file_bar and !origin_file_bar.text.strip_edges().is_empty():
		var input := origin_file_bar.text.strip_edges()
		# If it looks like a res:// path, use directly
		if input.begins_with("res://"):
			return input
		# Otherwise treat as class name and resolve to file path
		return _resolve_class_name_to_path(input)
	var script_editor := EditorInterface.get_script_editor()

	if script_editor:
		var current_script := script_editor.get_current_script()
		if current_script:
			return current_script.resource_path

	return ""

func _resolve_class_name_to_path(class_name_input: String) -> String:
	# Check if it's a built-in Godot class
	if ClassDB.class_exists(class_name_input):
		return class_name_input

	# Search project files for matching class_name
	var fs := EditorInterface.get_resource_filesystem()
	if fs:
		var result := _find_class_in_directory(fs.get_filesystem(), class_name_input)
		if !result.is_empty():
			return result

	return ""

func _find_class_in_directory(dir: EditorFileSystemDirectory, target_class: String) -> String:
	for i in range(dir.get_file_count()):
		var file_path := dir.get_file_path(i)

		if file_path.ends_with(".gd"):
			var file := FileAccess.open(file_path, FileAccess.READ)
			if file:
				# Only check first 20 lines for class_name
				var lines_checked := 0
				while !file.eof_reached() and lines_checked < 20:
					var line := file.get_line().strip_edges()
					if line.begins_with("class_name"):
						var parts := line.split(" ", false, 2)
						if parts.size() >= 2 and parts[1].strip_edges() == target_class:
							file.close()
							return file_path
					lines_checked += 1
				file.close()

	for i in range(dir.get_subdir_count()):
		var result := _find_class_in_directory(dir.get_subdir(i), target_class)
		if !result.is_empty():
			return result

	return ""

func _apply_type_filter() -> void:
	if _type_resolver == null:
		_type_resolver = TYPE_RESOLVER.new()

	if _type_filter == null:
		_type_filter = TYPE_FILTER.new()
	
	if !_type_resolver.is_built():
		_update_status("Building type map...")
		_type_resolver.build_type_map()
	
	# Check if the symbol is a type name — if so, skip member filtering
	_is_type_name_search = _type_resolver.is_known_type(_current_symbol)
	if _is_type_name_search:
		return
	
	# Check if the symbol is an enum value — auto-qualify and re-search
	if !_current_symbol.contains("."):
		var qualified_name : String = _type_resolver.get_qualified_enum_name(_current_symbol)
		if !qualified_name.is_empty():
			# Re-search with qualified name
			_current_symbol = qualified_name
			if search_bar:
				search_bar.text = qualified_name
			_search_results.clear()
			_search_in_project()
			_is_type_name_search = true
			return
	
	var current_file := _get_origin_file()
	
	var origin_type : String = _type_resolver.find_origin_type(_current_symbol, current_file)
	if origin_type.is_empty():
		_update_status("Could not determine origin type for '%s'" % _current_symbol)
		return
	
	var filtered : Array[Dictionary] = _type_filter.filter_results(_search_results, _current_symbol, origin_type, _type_resolver)
	_search_results = filtered

func _classify_reference(line_content: String, symbol: String) -> String:
	# If searching for a type name, classify how the type is used
	if _is_type_name_search:
		return _classify_type_usage(line_content, symbol)
	
	# Classify a reference by its declaration type.
	var trimmed := line_content.strip_edges()
	var escaped := _escape_regex_string(symbol)
	var regex := RegEx.new()
	
	# Static method
	if regex.compile("^static\\s+func\\s+" + escaped + "\\s*\\(") == OK and regex.search(trimmed):
		return "static_method"
	# Function definition
	if regex.compile("^func\\s+" + escaped + "\\s*\\(") == OK and regex.search(trimmed):
		return "method"
	# Signal declaration
	if regex.compile("^signal\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "signal"
	# Constant
	if regex.compile("^const\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "constant"
	# @export var
	if regex.compile("^@export.*\\bvar\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "export"
	# @onready var
	if regex.compile("^@onready\\s+var\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "onready"
	# Static var
	if regex.compile("^static\\s+var\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "static_var"
	# Plain var
	if regex.compile("^var\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "property"
	# Enum
	if regex.compile("^enum\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "constant"
	return ""

func _classify_type_usage(line_content: String, type_name: String) -> String:
	# Classify how a type name is used in a line.
	var trimmed := line_content.strip_edges()
	var escaped := _escape_regex_string(type_name)
	var regex := RegEx.new()
	
	# Enum declaration
	if regex.compile("^enum\\s+" + escaped + "\\s*\\{") == OK and regex.search(trimmed):
		return "type_decl"
	# class_name declaration
	if regex.compile("^class_name\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "type_decl"
	# extends
	if regex.compile("^extends\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "extends"
	# Instantiation: TypeName.new()
	if regex.compile(escaped + "\\.new\\s*\\(") == OK and regex.search(trimmed):
		return "instantiation"
	# Enum value access: TypeName.VALUE
	if regex.compile(escaped + "\\.\\w+") == OK and regex.search(trimmed):
		return "enum_access"
	# Return type: -> TypeName
	if regex.compile("->\\s*" + escaped + "\\b") == OK and regex.search(trimmed):
		return "return_type"
	# Type hint: : TypeName (var, param, for)
	if regex.compile(":\\s*" + escaped + "\\b") == OK and regex.search(trimmed):
		# Distinguish parameter vs variable type hint
		if regex.compile("^(?:static\\s+)?func\\s+") == OK and regex.search(trimmed):
			return "param_type"
		if regex.compile("^for\\s+") == OK and regex.search(trimmed):
			return "param_type"
		return "type_hint"
	# is TypeName (type check)
	if regex.compile("\\bis\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "type_check"
	# as TypeName (cast)
	if regex.compile("\\bas\\s+" + escaped + "\\b") == OK and regex.search(trimmed):
		return "cast"
	return ""

func _get_classification_icon(ref_tag: String) -> Texture:
	match ref_tag:
		"method":
			return ICON_METHOD
		"static_method":
			return ICON_STATIC
		"static_var":
			return ICON_STATIC
		"signal":
			return ICON_SIGNAL
		"property":
			return ICON_PROPERTY
		"constant":
			return ICON_CONSTANT
		"export":
			return ICON_ANNOTATION
		"onready":
			return ICON_ANNOTATION
		# Type usage icons
		"type_decl":
			return ICON_CONSTANT
		"extends":
			return ICON_OVERRIDE
		"instantiation":
			return ICON_METHOD
		"return_type":
			return ICON_METHOD
		"param_type":
			return ICON_PROPERTY
		"type_hint":
			return ICON_PROPERTY
		"type_check":
			return ICON_CONSTANT
		"cast":
			return ICON_CONSTANT
		"enum_access":
			return ICON_CONSTANT

	return null

func _get_classification_color(ref_tag: String) -> Color:
	match ref_tag:
		"method":
			return Color(1.0, 0.8, 0.5)
		"static_method":
			return Color(0.8, 0.7, 1.0)
		"signal":
			return Color(0.7, 0.8, 1.0)
		"property":
			return Color(0.8, 1.0, 0.6)
		"static_var":
			return Color(0.8, 0.7, 1.0)
		"constant":
			return Color(0.9, 0.6, 0.6)
		"export":
			return Color(0.6, 0.9, 0.8)
		"onready":
			return Color(0.6, 0.9, 0.8)
		# Type usage colors
		"type_decl":
			return Color(1.0, 0.9, 0.4)
		"extends":
			return Color(0.6, 0.8, 1.0)
		"instantiation":
			return Color(1.0, 0.7, 0.4)
		"return_type":
			return Color(0.7, 0.9, 0.7)
		"param_type":
			return Color(0.7, 0.9, 0.7)
		"type_hint":
			return Color(0.8, 1.0, 0.6)
		"type_check":
			return Color(0.9, 0.8, 1.0)
		"cast":
			return Color(0.9, 0.8, 1.0)
		"enum_access":
			return Color(0.9, 0.6, 0.6)

	return Color(0.9, 0.9, 0.9)

func _get_class_name_for_file(file_path: String) -> String:
	# Get the class_name from a .gd file. Returns empty if no class_name is declared.
	if file_path.is_empty() or !file_path.ends_with(".gd"):
		return ""

	if !FileAccess.file_exists(file_path):
		return ""

	var file : FileAccess = FileAccess.open(file_path, FileAccess.READ)

	if !file:
		print("Error: Cannot open file %s for class_name lookup" % file_path.get_file())
		return ""

	var lines_checked := 0

	while !file.eof_reached() and lines_checked < 30:
		var line : String = file.get_line().strip_edges()
		if line.begins_with("class_name "):
			var parts : PackedStringArray = line.split(" ", false, 2)
			if parts.size() >= 2:
				file.close()
				return parts[1].strip_edges()
		lines_checked += 1

	file.close()
	return ""

func _get_extends_for_file(file_path: String) -> String:
	# Get the extends value from a .gd file.
	if file_path.is_empty() or !file_path.ends_with(".gd"):
		return ""

	if !FileAccess.file_exists(file_path):
		return ""

	var file : FileAccess = FileAccess.open(file_path, FileAccess.READ)

	if !file:
		print("Error: Cannot open file %s for extends lookup" % file_path.get_file())
		return ""

	var lines_checked := 0

	while !file.eof_reached() and lines_checked < 30:
		var line : String = file.get_line().strip_edges()

		if line.begins_with("extends "):
			var parts : PackedStringArray = line.split(" ", false, 2)
			if parts.size() >= 2:
				file.close()
				return parts[1].strip_edges()

		lines_checked += 1

	file.close()
	return ""

func _extends_chain_contains(file_path: String, target_class: String) -> bool:
	# Check if a file's extends chain includes the target class (walks full depth).
	var current_extends : String = _get_extends_for_file(file_path)
	var visited : Dictionary = {}

	while !current_extends.is_empty() and !visited.has(current_extends):
		visited[current_extends] = true

		if current_extends == target_class:
			return true

		if _is_parent_class(target_class, current_extends):
			return true

		if ClassDB.class_exists(current_extends):
			if ClassDB.class_exists(target_class):
				return ClassDB.is_parent_class(current_extends, target_class)
			return false

		current_extends = _get_extends_for_class(current_extends)

	return false

func _is_parent_class(parent: String, child: String) -> bool:
	# Check if parent is an ancestor of child (custom classes + ClassDB).
	if parent == child:
		return false
		
	if ClassDB.class_exists(parent) and ClassDB.class_exists(child):
		return ClassDB.is_parent_class(child, parent)

	var current : String = child
	var visited : Dictionary = {}

	while !current.is_empty() and !visited.has(current):
		visited[current] = true
		var parent_class : String = _get_extends_for_class(current)

		if parent_class == parent:
			return true

		if ClassDB.class_exists(parent_class) and ClassDB.class_exists(parent):
			return ClassDB.is_parent_class(parent_class, parent)

		current = parent_class

	return false

func _is_sibling_class(class_a: String, class_b: String) -> bool:
	# Siblings share a common custom parent (not built-in).
	if class_a.is_empty() or class_b.is_empty() or class_a == class_b:
		return false

	var parent_a : String = _get_extends_for_class(class_a)
	var parent_b : String = _get_extends_for_class(class_b)

	if parent_a.is_empty() or parent_b.is_empty():
		return false

	if ClassDB.class_exists(parent_a):
		return false

	return parent_a == parent_b

func _get_extends_for_class(class_name_input: String) -> String:
	# Find what a custom class extends by searching project files.
	if ClassDB.class_exists(class_name_input):
		return ClassDB.get_parent_class(class_name_input)
	var fs : EditorFileSystem = EditorInterface.get_resource_filesystem()
	if !fs:
		return ""
	return _find_extends_in_directory(fs.get_filesystem(), class_name_input)

func _find_extends_in_directory(dir: EditorFileSystemDirectory, target_class: String) -> String:
	for i in range(dir.get_file_count()):
		var file_path : String = dir.get_file_path(i)

		if file_path.ends_with(".gd"):
			var file : FileAccess = FileAccess.open(file_path, FileAccess.READ)

			if file:
				var found_class := ""
				var found_extends := ""
				var lines_checked := 0

				while !file.eof_reached() and lines_checked < 20:
					var line : String = file.get_line().strip_edges()
					if line.begins_with("class_name "):
						var parts : PackedStringArray = line.split(" ", false, 2)
						if parts.size() >= 2:
							found_class = parts[1].strip_edges()
					elif line.begins_with("extends "):
						var parts : PackedStringArray = line.split(" ", false, 2)
						if parts.size() >= 2:
							found_extends = parts[1].strip_edges()
					lines_checked += 1

				file.close()
				if found_class == target_class and !found_extends.is_empty():
					return found_extends

	for i in range(dir.get_subdir_count()):
		var result : String = _find_extends_in_directory(dir.get_subdir(i), target_class)
		if !result.is_empty():
			return result

	return ""

func _on_item_activated() -> void:
	var selected = results_tree.get_selected()
	if not selected:
		return
	
	var metadata = selected.get_metadata(0)
	if not metadata or not metadata.has("file_path"):
		return
	
	# Navigate to the reference
	if metadata.has("line_number"):
		_navigate_to_reference(metadata["file_path"], metadata["line_number"], metadata.get("column", 0))

func _on_item_selected() -> void:
	var selected = results_tree.get_selected()
	if not selected:
		return
		
	var metadata = selected.get_metadata(0)
	if metadata:
		if metadata.has("type") and metadata["type"] == "file":
			# File item selected - show file info, clear code display
			var file_path = metadata["path"]
			var relative_path = file_path.replace("res://", "")
			_update_status("📁 %s" % relative_path)
			_clear_code_display()
		elif metadata.has("file_path") and metadata.has("line_number"):
			# Reference item selected - show code content and update status
			_update_code_display(metadata)
			var file_name = metadata["file_path"].get_file()
			var line_num = metadata["line_number"]
			var relative_path = metadata["file_path"].replace("res://", "")
			_update_status("📍 Line %d in %s (%s)" % [line_num, file_name, relative_path])

func _navigate_to_reference(file_path: String, line_number: int, column: int) -> void:
	# Open the file in the script editor
	var script = ResourceLoader.load(file_path)
	if script and script is Script:
		EditorInterface.edit_script(script)
		
		# Navigate to specific line
		var script_editor = EditorInterface.get_script_editor()
		if script_editor:
			script_editor.goto_line(line_number - 1)
			
			# Focus on the specific column if possible
			var current_editor = script_editor.get_current_editor()
			if current_editor:
				var code_edit : CodeEdit = current_editor.get_base_editor()
				if code_edit:
					code_edit.set_caret_line(line_number - 1)
					code_edit.set_caret_column(column)
					code_edit.grab_focus()
	else:
		print("Error: Cannot navigate to %s:%d" % [file_path.get_file(), line_number])

func _display_results_fallback() -> void:
	"""Fallback method to display results when Tree component is not available"""
	var total_refs = _search_results.size()
	if total_refs > 0:
		var file_groups = {}
		for result in _search_results:
			var file_path = result["file_path"]
			if not file_groups.has(file_path):
				file_groups[file_path] = []
			file_groups[file_path].append(result)
		
		var total_files = file_groups.size()
		_update_results_info("%d references in %d files" % [total_refs, total_files])
		
		# Try to create a simple Tree component dynamically
		_create_fallback_tree()
	else:
		_update_results_info("No references found")

func _create_fallback_tree() -> void:
	"""Create a Tree component dynamically when the scene component is missing"""
	# Find the left panel where the tree should be
	var left_panel = get_node_or_null("MainContainer/MainContent/LeftPanel")
	if not left_panel:
		print("Error: Cannot find LeftPanel for tree creation")
		return
	
	# Check if there's already a Tree somewhere
	var existing_tree = _recursive_find_by_type(left_panel, Tree)
	if existing_tree:
		results_tree = existing_tree
		_display_results()
		return
	
	# Create a new Tree component
	var new_tree = Tree.new()
	new_tree.name = "FallbackResultsTree"
	new_tree.columns = 2
	new_tree.column_titles_visible = true
	new_tree.hide_root = true
	new_tree.select_mode = Tree.SELECT_SINGLE
	new_tree.set_column_title(0, "File / Reference")
	new_tree.set_column_title(1, "Line")
	new_tree.set_column_expand_ratio(0, 3.0)
	new_tree.set_column_expand_ratio(1, 1.0)
	
	# Connect signals
	new_tree.item_activated.connect(_on_item_activated)
	new_tree.item_selected.connect(_on_item_selected)
	
	# Add to the left panel
	var insert_position = 1
	if left_panel.get_child_count() > insert_position:
		left_panel.add_child(new_tree)
		left_panel.move_child(new_tree, insert_position)
	else:
		left_panel.add_child(new_tree)
	
	# Set size flags to expand
	new_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	
	# Update our reference and try again
	results_tree = new_tree
	_display_results()

func _update_status(message: String) -> void:
	if status_label:
		status_label.text = message

# Public method to show this panel in the bottom dock
func show_and_focus() -> void:
	show()
	if search_bar:
		search_bar.grab_focus()
