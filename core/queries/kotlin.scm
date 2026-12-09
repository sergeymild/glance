[
  (line_comment)
  (block_comment)
  (shebang)
] @comment

[
  (string_literal)
  (multiline_string_literal)
  (character_literal)
] @string

(escape_sequence) @string

[
  (number_literal)
  (float_literal)
] @number

[
  "abstract" "actual" "annotation" "as" "as?" "by" "catch" "class" "companion"
  "const" "constructor" "crossinline" "data" "delegate" "do" "dynamic" "else"
  "enum" "expect" "external" "field" "file" "final" "finally" "for" "fun" "get"
  "if" "import" "in" "infix" "init" "inline" "inner" "interface" "internal" "is"
  "lateinit" "noinline" "object" "open" "operator" "out" "override" "package"
  "param" "private" "property" "protected" "public" "receiver" "return"
  "return@" "sealed" "set" "setparam" "super" "super@" "suspend" "tailrec"
  "this" "this@" "throw" "try" "typealias" "val" "var" "vararg" "when" "where"
  "while"
] @keyword

(this_expression) @keyword
(super_expression) @keyword

[
  "!" "!!" "!=" "!==" "%" "%=" "&&" "*" "*=" "+" "++" "+=" "-" "--" "-=" "->"
  "/" "/=" "<" "<=" "=" "==" "===" ">" ">=" "?." "?:" ".." "..<" "||" "::"
] @operator

[
  "(" ")" "[" "]" "{" "}" "," ";" ":" "."
] @punctuation

(user_type (identifier) @type)
(class_declaration name: (identifier) @type)
(object_declaration name: (identifier) @type)
(type_alias type: (identifier) @type)
(type_parameter (identifier) @type)

(function_declaration name: (identifier) @function)
(call_expression (identifier) @function)
(call_expression (navigation_expression (identifier) @function .))

(annotation (user_type (identifier) @attribute))
(annotation (constructor_invocation (user_type (identifier) @attribute)))

(parameter (identifier) @variable)
(class_parameter (identifier) @variable)
