@tool
extends EditorContextMenuPlugin
# =============================================================================	
# Author: TGreb92
# Symbol Navigator
#
# Find References - Context Menu
# =============================================================================	
const SEARCH_ICON := preload("res://addons/_Godot-IDE_/shared_resources/search.svg")

var _plugin : EditorPlugin = null


func _init(plugin : EditorPlugin) -> void:
	_plugin = plugin

func _popup_menu(_paths : PackedStringArray) -> void:
	if IDE.is_context_menu_visible("Find References"):
		add_context_menu_item("Find References", _on_find_references, SEARCH_ICON)

func _on_find_references(_arg : Variant) -> void:
	if !is_instance_valid(_plugin):
		return

	var selected_text : String = _get_selected_text()

	var panel : Control = _plugin.get(&"_find_references_panel")
	if !is_instance_valid(panel):
		if _plugin.has_method(&"_setup_bottom_panel"):
			_plugin.call(&"_setup_bottom_panel")
		panel = _plugin.get(&"_find_references_panel")

	if is_instance_valid(panel):
		_plugin.make_bottom_panel_item_visible(panel)
		if !selected_text.is_empty() and panel.has_method(&"search_symbol"):
			panel.search_symbol(selected_text)
		else:
			if panel.has_method(&"clear_search"):
				panel.clear_search()
			elif panel.get(&"search_bar"):
				panel.get(&"search_bar").text = ""

			if panel.has_method(&"show_and_focus"):
				panel.show_and_focus()

func _get_selected_text() -> String:
	var script_editor : ScriptEditor = EditorInterface.get_script_editor()
	if !script_editor:
		return ""

	var current_editor : ScriptEditorBase = script_editor.get_current_editor()
	if !current_editor:
		return ""

	var code_edit : CodeEdit = current_editor.get_base_editor()
	if !code_edit:
		return ""

	return code_edit.get_selected_text().strip_edges()
