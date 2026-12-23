module conformance

import json2
import math
import regex

// check_schema_draft_2020_12 checks basic Draft 2020-12 validity of a parsed JSON Schema object.
pub fn check_schema_draft_2020_12(schema map[string]json2.Any) []string {
	mut errors := []string{}
	if sv := schema['\$schema'] {
		if sv is string {
			if !sv.contains('2020-12') {
				errors << 'missing Draft 2020-12 \$schema'
			}
		} else {
			errors << '\$schema must be a string'
		}
	} else {
		errors << 'missing Draft 2020-12 \$schema'
	}
	if defs := schema['\$defs'] {
		if defs !is map[string]json2.Any {
			errors << '\$defs must be an object'
		}
	}
	if props := schema['properties'] {
		if props !is map[string]json2.Any {
			errors << 'properties must be an object'
		}
	}
	return errors
}

// validate_json_against_schema validates `instance` against a Draft 2020-12 `schema` object.
pub fn validate_json_against_schema(instance json2.Any, schema map[string]json2.Any) []string {
	mut errors := []string{}
	validate_node(instance, schema, schema, '$', 0, mut errors)
	return errors
}

fn validate_node(instance json2.Any, schema map[string]json2.Any, root map[string]json2.Any, path string, depth int, mut errors []string) {
	if depth > 64 {
		errors << '${path}: schema reference recursion limit exceeded'
		return
	}

	if ref_val := schema['\$ref'] {
		if ref_val is string {
			if resolved := resolve_ref(ref_val, root) {
				validate_node(instance, resolved, root, path, depth + 1, mut errors)
				return
			}
			errors << '${path}: unresolved \$ref ${ref_val}'
			return
		}
	}

	if any_of := schema['anyOf'] {
		if any_of is []json2.Any {
			mut matched := false
			for sub in any_of {
				if sub is map[string]json2.Any {
					mut sub_errs := []string{}
					validate_node(instance, sub, root, path, depth + 1, mut sub_errs)
					if sub_errs.len == 0 {
						matched = true
						break
					}
				}
			}
			if !matched {
				errors << '${path}: value does not match anyOf schemas'
			}
		}
	}

	if one_of := schema['oneOf'] {
		if one_of is []json2.Any {
			mut matches := 0
			for sub in one_of {
				if sub is map[string]json2.Any {
					mut sub_errs := []string{}
					validate_node(instance, sub, root, path, depth + 1, mut sub_errs)
					if sub_errs.len == 0 {
						matches++
					}
				}
			}
			if matches != 1 {
				errors << '${path}: value matched ${matches} oneOf schemas (expected 1)'
			}
		}
	}

	if const_val := schema['const'] {
		if !json_equal(instance, const_val) {
			errors << '${path}: expected const ${const_val.str()}'
		}
	}

	if enum_val := schema['enum'] {
		if enum_val is []json2.Any {
			mut found := false
			for item in enum_val {
				if json_equal(instance, item) {
					found = true
					break
				}
			}
			if !found {
				errors << '${path}: value ${instance.str()} is not in enum'
			}
		}
	}

	if type_val := schema['type'] {
		if !matches_schema_type(instance, type_val) {
			errors << '${path}: expected type ${type_val.str()}'
			return
		}
	}

	match instance {
		string {
			validate_string(instance, schema, path, mut errors)
		}
		f64 {
			validate_number(instance, schema, path, mut errors)
		}
		int {
			validate_number(f64(instance), schema, path, mut errors)
		}
		i64 {
			validate_number(f64(instance), schema, path, mut errors)
		}
		[]json2.Any {
			validate_array(instance, schema, root, path, depth, mut errors)
		}
		map[string]json2.Any {
			validate_object(instance, schema, root, path, depth, mut errors)
		}
		else {}
	}
}

fn validate_string(val string, schema map[string]json2.Any, path string, mut errors []string) {
	if min_len := schema['minLength'] {
		n := to_int(min_len)
		if val.runes().len < n {
			errors << '${path}: string length ${val.runes().len} < minLength ${n}'
		}
	}
	if pat := schema['pattern'] {
		if pat is string {
			matched := match_json_pattern(val, pat) or {
				errors << '${path}: invalid schema pattern ${pat}: ${err.msg()}'
				return
			}
			if !matched {
				errors << "${path}: string '${val}' does not match pattern ${pat}"
			}
		}
	}
	if fmt := schema['format'] {
		if fmt is string {
			if fmt == 'uri' && !val.contains('://') && !val.starts_with('urn:') {
				errors << "${path}: string '${val}' is not a valid uri"
			} else if fmt == 'date-time' && !is_iso_datetime(val) {
				errors << "${path}: string '${val}' is not a valid date-time"
			}
		}
	}
}

fn validate_number(val f64, schema map[string]json2.Any, path string, mut errors []string) {
	if min_v := schema['minimum'] {
		mv := to_f64(min_v)
		if val < mv {
			errors << '${path}: ${val} < minimum ${mv}'
		}
	}
	if max_v := schema['maximum'] {
		mv := to_f64(max_v)
		if val > mv {
			errors << '${path}: ${val} > maximum ${mv}'
		}
	}
}

fn validate_array(arr []json2.Any, schema map[string]json2.Any, root map[string]json2.Any, path string, depth int, mut errors []string) {
	if min_items := schema['minItems'] {
		n := to_int(min_items)
		if arr.len < n {
			errors << '${path}: array length ${arr.len} < minItems ${n}'
		}
	}
	if uniq := schema['uniqueItems'] {
		if uniq is bool && uniq {
			for i in 0 .. arr.len {
				for j in i + 1 .. arr.len {
					if json_equal(arr[i], arr[j]) {
						errors << '${path}: array items must be unique (duplicate at index ${j})'
						break
					}
				}
			}
		}
	}
	if items_schema := schema['items'] {
		if items_schema is map[string]json2.Any {
			for idx, item in arr {
				validate_node(item, items_schema, root, '${path}[${idx}]', depth + 1, mut errors)
			}
		}
	}
}

fn validate_object(obj map[string]json2.Any, schema map[string]json2.Any, root map[string]json2.Any, path string, depth int, mut errors []string) {
	if min_props := schema['minProperties'] {
		n := to_int(min_props)
		if obj.len < n {
			errors << '${path}: object has ${obj.len} properties (< minProperties ${n})'
		}
	}
	if req := schema['required'] {
		if req is []json2.Any {
			for r in req {
				if r is string {
					if r !in obj {
						errors << "${path}: missing required property '${r}'"
					}
				}
			}
		}
	}
	mut props := map[string]json2.Any{}
	if p := schema['properties'] {
		if p is map[string]json2.Any {
			props = p.clone()
		}
	}
	mut keys := obj.keys()
	keys.sort()
	for k in keys {
		val := obj[k] or { continue }
		child_path := if path == '$' { k } else { '${path}.${k}' }
		if prop_schema := props[k] {
			if prop_schema is map[string]json2.Any {
				validate_node(val, prop_schema, root, child_path, depth + 1, mut errors)
			}
		} else if add_props := schema['additionalProperties'] {
			match add_props {
				bool {
					if !add_props {
						errors << "${path}: unexpected additional property '${k}'"
					}
				}
				map[string]json2.Any {
					validate_node(val, add_props, root, child_path, depth + 1, mut errors)
				}
				else {}
			}
		}
	}
}

fn resolve_ref(ref_str string, root map[string]json2.Any) ?map[string]json2.Any {
	if !ref_str.starts_with('#/') {
		return none
	}
	parts := ref_str[2..].split('/')
	mut cur := json2.Any(root)
	for part in parts {
		unescaped := part.replace('~1', '/').replace('~0', '~')
		if cur is map[string]json2.Any {
			cur = cur[unescaped] or { return none }
		} else {
			return none
		}
	}
	if cur is map[string]json2.Any {
		return cur
	}
	return none
}

fn matches_schema_type(instance json2.Any, type_val json2.Any) bool {
	if type_val is string {
		return is_single_schema_type(instance, type_val)
	}
	if type_val is []json2.Any {
		for t in type_val {
			if t is string && is_single_schema_type(instance, t) {
				return true
			}
		}
		return false
	}
	return true
}

fn is_single_schema_type(instance json2.Any, expected string) bool {
	match expected {
		'string' {
			return instance is string
		}
		'boolean' {
			return instance is bool
		}
		'null' {
			return instance is json2.Null
		}
		'array' {
			return instance is []json2.Any
		}
		'object' {
			return instance is map[string]json2.Any
		}
		'number' {
			return is_json_number(instance)
		}
		'integer' {
			return is_json_integer(instance)
		}
		else {
			return true
		}
	}
}

fn is_json_number(v json2.Any) bool {
	return v is f64 || v is f32 || v is int || v is i64 || v is i32 || v is i16 || v is i8 || v is u64
		|| v is u32 || v is u16 || v is u8
}

fn is_json_integer(v json2.Any) bool {
	match v {
		int, i64, i32, i16, i8, u64, u32, u16, u8 {
			return true
		}
		f64 {
			return !math.is_nan(v) && !math.is_inf(v, 0) && math.trunc(v) == v
		}
		f32 {
			return !math.is_nan(f64(v)) && !math.is_inf(f64(v), 0) && math.trunc(f64(v)) == f64(v)
		}
		else {
			return false
		}
	}
}

fn to_f64(v json2.Any) f64 {
	match v {
		f64 { return v }
		f32 { return f64(v) }
		int { return f64(v) }
		i64 { return f64(v) }
		u64 { return f64(v) }
		else { return 0.0 }
	}
}

fn to_int(v json2.Any) int {
	return int(to_f64(v))
}

fn json_equal(a json2.Any, b json2.Any) bool {
	if is_json_number(a) && is_json_number(b) {
		return to_f64(a) == to_f64(b)
	}
	if a is string && b is string {
		return a == b
	}
	if a is bool && b is bool {
		return a == b
	}
	if a is json2.Null && b is json2.Null {
		return true
	}
	if a is []json2.Any && b is []json2.Any {
		if a.len != b.len {
			return false
		}
		for i in 0 .. a.len {
			if !json_equal(a[i], b[i]) {
				return false
			}
		}
		return true
	}
	if a is map[string]json2.Any && b is map[string]json2.Any {
		if a.len != b.len {
			return false
		}
		for k, av in a {
			bv := b[k] or { return false }
			if !json_equal(av, bv) {
				return false
			}
		}
		return true
	}
	return false
}

fn is_iso_datetime(s string) bool {
	// Lightweight ISO-8601 date-time check (YYYY-MM-DDTHH:MM:SS...)
	if s.len < 19 {
		return false
	}
	mut re := regex.regex_opt('^[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}') or {
		return false
	}
	start, _ := re.find(s)
	return start == 0
}

// match_json_pattern evaluates a JSON Schema ECMA-262 regex pattern against `val`.
pub fn match_json_pattern(val string, raw_pattern string) !bool {
	mut pat := raw_pattern
	// Support common Draft 2020-12 / Vulpi negative lookahead prefixes without libpcre2.
	if pat.starts_with('^(?!(javascript|data|vbscript)$)') {
		if val in ['javascript', 'data', 'vbscript'] {
			return false
		}
		pat = '^' + pat['^(?!(javascript|data|vbscript)$)'.len..]
	} else if pat.starts_with('^(?!(javascript|data|vbscript):)') {
		if val.starts_with('javascript:') || val.starts_with('data:') || val.starts_with('vbscript:') {
			return false
		}
		pat = '^' + pat['^(?!(javascript|data|vbscript):)'.len..]
	} else if pat.starts_with('^(?!/)(?!.*\\.\\.)') {
		if val.starts_with('/') || val.contains('..') {
			return false
		}
		pat = '^' + pat['^(?!/)(?!.*\\.\\.)'.len..]
	}

	if pat == '^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$' {
		return match_simple_regex(val, '^#[0-9a-fA-F]{6}$')!
			|| match_simple_regex(val, '^#[0-9a-fA-F]{8}$')!
	}
	return match_simple_regex(val, pat)
}

fn match_simple_regex(val string, pat string) !bool {
	mut re := regex.regex_opt(pat)!
	if pat.starts_with('^') && pat.ends_with('$') {
		return re.matches_string(val)
	}
	start, _ := re.find(val)
	if pat.starts_with('^') {
		return start == 0
	}
	return start >= 0
}
