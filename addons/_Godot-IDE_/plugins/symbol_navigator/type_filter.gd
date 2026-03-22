@tool
extends RefCounted
# =============================================================================	
# Author: TGreb92
# Symbol Navigator
#
# Type filter - filters search results based on type compatibility
# =============================================================================	

var _regex_dot_access : RegEx
var _regex_declaration : RegEx

func _init() -> void:
	_regex_dot_access = RegEx.new()
	_regex_dot_access.compile("(\\w+)\\.")

	_regex_declaration = RegEx.new()
	_regex_declaration.compile("^\\s*(?:(?:static\\s+)?func|var|signal|const|enum|class)\\s+")


func filter_results(results: Array[Dictionary], symbol: String, origin_type: String, resolver) -> Array[Dictionary]:
	var filtered : Array[Dictionary] = []

	for result in results:
		var file_path : String = result.get("file_path", "")
		var line_content : String = result.get("line_content", "")
		var line_number : int = result.get("line_number", 0)

		if _should_keep(file_path, line_content, line_number, symbol, origin_type, resolver):
			filtered.append(result)

	return filtered


func _should_keep(file_path: String, line_content: String, line_number: int, symbol: String, origin_type: String, resolver) -> bool:
	var trimmed := line_content.strip_edges()
	var file_class : String = resolver.get_class_for_file(file_path)
	var is_related : bool = resolver.inherits_from(file_class, origin_type) or resolver.inherits_from(origin_type, file_class) or _is_sibling(file_class, origin_type, resolver)

	# Keep declarations only from related files
	if _is_declaration(trimmed, symbol):
		return is_related

	# Check if symbol is accessed via dot notation: caller.symbol
	var dot_pos := line_content.find("." + symbol)
	if dot_pos > 0:
		var caller := _extract_caller(line_content, dot_pos)
		if caller.is_empty():
			return false

		if caller == "self" or caller == "super":
			return is_related

		# Resolve caller's type
		var caller_type : String = resolver.resolve_variable_type(file_path, caller, line_number)
		if caller_type.is_empty():
			return false

		return resolver.inherits_from(caller_type, origin_type) or resolver.inherits_from(origin_type, caller_type) or _is_sibling(caller_type, origin_type, resolver)

	# Standalone usage (no dot before symbol)
	return is_related


func _is_declaration(trimmed_line: String, symbol: String) -> bool:
	# Check func declaration
	if trimmed_line.begins_with("func " + symbol + "(") or trimmed_line.begins_with("static func " + symbol + "("):
		return true

	# Check var declaration
	if trimmed_line.begins_with("var " + symbol) or trimmed_line.begins_with("@export") or trimmed_line.begins_with("@onready"):
		if symbol in trimmed_line:
			var r := RegEx.new()
			r.compile("(?:var|@export[^\\n]*var|@onready\\s+var)\\s+" + symbol + "\\b")
			if r.search(trimmed_line):
				return true

	# Check signal declaration
	if trimmed_line.begins_with("signal " + symbol):
		return true

	return false


func _extract_caller(line: String, dot_pos: int) -> String:
	# Walk backwards from dot_pos to find the caller identifier
	var end := dot_pos - 1
	while end >= 0 and line[end] == " ":
		end -= 1

	if end < 0:
		return ""

	# Check for closing paren (method call result)
	if line[end] == ")":
		return ""  # Can't easily resolve chained calls

	var start := end
	while start > 0 and _is_identifier_char(line[start - 1]):
		start -= 1

	if start > end:
		return ""

	return line.substr(start, end - start + 1)


func _is_identifier_char(c: String) -> bool:
	return c == "_" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9")


func _is_sibling(class_a: String, class_b: String, resolver) -> bool:
	# Siblings share a common custom parent (not built-in like Node, RefCounted)
	if class_a.is_empty() or class_b.is_empty() or class_a == class_b:
		return false

	var parent_a : String = resolver.get_parent_class(class_a) if resolver.has_method("get_parent_class") else ""
	var parent_b : String = resolver.get_parent_class(class_b) if resolver.has_method("get_parent_class") else ""

	if parent_a.is_empty() or parent_b.is_empty():
		return false

	# Only consider custom class parents as siblings, not built-in ones
	if ClassDB.class_exists(parent_a):
		return false
		
	return parent_a == parent_b
