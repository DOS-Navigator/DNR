; Written for dn: tree-sitter-kotlin-ng comes without colours
["abstract" "actual" "annotation" "as" "as?" "by" "catch" "class" "companion" "const" "constructor" "crossinline" "data" "do" "else"
 "enum" "expect" "external" "final" "finally" "for" "fun" "get" "if" "import" "in" "!in" "infix" "init" "inline" "inner" "interface"
 "internal" "is" "!is" "lateinit" "noinline" "object" "open" "operator" "out" "override" "package" "private" "protected" "public"
 "return" "return@" "sealed" "set" "super" "super@" "suspend" "tailrec" "this" "this@" "throw" "try" "typealias" "val" "value" "var"
 "vararg" "when" "where" "while"] @keyword
(string_literal) @string
(multiline_string_literal) @string
(character_literal) @string
(interpolation) @none
(number_literal) @number
(float_literal) @number
((identifier) @constant (#match? @constant "^(true|false|null)$"))
((identifier) @constant (#match? @constant "^[A-Z][A-Z0-9_]+$"))
(function_declaration name: (identifier) @function)
(call_expression . (identifier) @function)
(call_expression . (navigation_expression (identifier) @function .))
(class_declaration name: (identifier) @type)
(object_declaration name: (identifier) @type)
(user_type) @type
(annotation) @attribute
(package_header (qualified_identifier) @module)
(import (qualified_identifier) @module)
(label) @label
(line_comment) @comment
(block_comment) @comment
(shebang) @comment