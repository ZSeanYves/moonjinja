// ============================================================
// MoonbitJinja — Parser
// ============================================================

///|
priv struct Cursor {
  filter_tags : Map[String, String]
  mut val : Int32
  spans : Array[SourceSpan]
  mut usage : MacroUsage?
}

///|
priv struct VarPath {
  parts : Array[String]
}

///|
priv struct Call {
  name : String
  args : Array[Argument]
}

///|
priv enum Argument {
  Positional(Expr)
  Named(String, Expr)
  Spread(Expr)
  SpreadKeywords(Expr)
}

///|
priv struct MacroParam {
  name : String
  default : Expr?
}

// ==================== Operators ====================

///|
#derive(Eq)
priv enum BinOp {
  Add
  Sub
  Mul
  Div
  FloorDiv
  Mod
  Pow
  Concat
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
  And
  Or
  In
  NotIn
}

///|
fn op_to_binop(op : String) -> BinOp? {
  match op {
    "+" => Some(BinOp::Add)
    "-" => Some(BinOp::Sub)
    "*" => Some(BinOp::Mul)
    "/" => Some(BinOp::Div)
    "//" => Some(BinOp::FloorDiv)
    "%" => Some(BinOp::Mod)
    "**" => Some(BinOp::Pow)
    "~" => Some(BinOp::Concat)
    "==" => Some(BinOp::Eq)
    "!=" => Some(BinOp::Ne)
    "<" => Some(BinOp::Lt)
    "<=" => Some(BinOp::Le)
    ">" => Some(BinOp::Gt)
    ">=" => Some(BinOp::Ge)
    "and" => Some(BinOp::And)
    "or" => Some(BinOp::Or)
    "in" => Some(BinOp::In)
    "not in" => Some(BinOp::NotIn)
    _ => None
  }
}

///|
fn precedence(op : BinOp) -> Int32 {
  match op {
    BinOp::Pow => 80
    BinOp::Mul | BinOp::Div | BinOp::FloorDiv | BinOp::Mod => 70
    BinOp::Concat => 65
    BinOp::Add | BinOp::Sub => 60
    BinOp::Lt | BinOp::Le | BinOp::Gt | BinOp::Ge | BinOp::In | BinOp::NotIn =>
      50
    BinOp::Eq | BinOp::Ne => 50
    BinOp::And => 30
    BinOp::Or => 20
  }
}

///|
priv enum UnOp {
  Not
  Neg
  Pos
}

// ==================== AST ====================

///|
priv struct MacroUsage {
  mut varargs : Bool
  mut kwargs : Bool
  mut caller : Bool
}

///|
priv struct MacroBody {
  params : Array[MacroParam]
  usage : MacroUsage
  body : Array[Expr]
}

///|
priv struct LoopSpec {
  names : Array[String]
  iterable : Expr
  predicate : Expr?
  body : Array[Expr]
  else_body : Array[Expr]
  recursive : Bool
}

///|
priv struct BlockSpec {
  body : Array[Expr]
  scoped : Bool
  required : Bool
}

///|
priv enum Expr {
  TextNode(String)
  Var(VarPath)
  Literal(Value)
  ListLiteral(Array[Expr])
  TupleLiteral(Array[Expr])
  Unpack(Array[String], Expr)
  MapLiteral(Array[(String, Expr)])
  Unary(UnOp, Expr)
  Binary(Expr, BinOp, Expr)
  Conditional(Expr, Expr, Expr?)
  Index(Expr, Expr)
  Attribute(Expr, String)
  Slice(Expr, Expr?, Expr?, Expr?)
  Do(Expr)
  Output(Expr, SourceSpan)
  TestCall(Expr, String, Bool, Array[Argument])
  FunctionCall(Call)
  Invoke(Expr, Array[Argument])
  FilterChain(Expr, Array[Call])
  IfBlock(Expr, Array[Expr], Array[Expr])
  ForBlock(LoopSpec)
  IncludeNode(Expr, Bool, Bool)
  BlockNode(String, BlockSpec)
  SetStmt(String, Expr)
  SetAttribute(String, String, Expr)
  Capture(String?, Array[Call], Array[Expr])
  Autoescape(Expr, Array[Expr])
  WithBlock(Map[String, Expr], Array[Expr])
  MacroDef(String, MacroBody)
  CallBlock(Call, MacroBody)
  ImportNode(Expr, String, Bool)
  FromImportNode(Expr, Array[(String, String)], Bool)
  ExtendsNode(Expr)
  Break
  Continue
}

// 顶层模板（用于继承支持）

///|
priv struct Template {
  parent : Expr?
  prefix : Array[Expr]
  setup : Array[Expr]
  blocks : Map[String, BlockSpec]
  body : Array[Expr]
}

///|
fn is_block_start(t : Token) -> Bool {
  match t {
    BlockStart => true
    _ => false
  }
}

///|
fn is_block_end(t : Token) -> Bool {
  match t {
    BlockEnd => true
    _ => false
  }
}

///|
fn is_var_end(t : Token) -> Bool {
  match t {
    VarEnd => true
    _ => false
  }
}

///|
///调试用，
fn parse_fail(
  _i : Cursor,
  _tokens : Array[Token],
  _len : Int32,
  msg : String,
) -> String raise JinjaError {
  //let from = if i.val >= 3 { i.val - 3 } else { 0 }
  //let to = if i.val + 3 < len { i.val + 3 } else { len - 1 }

  // 收集并拼成一行
  //let near : Array[String] = []
  //for k in from..=to {
  //  near.push(token_to_string(tokens[k]))
  //}
  ////println("PARSE ERROR at index=\{i.val}")
  ////println("NEAR TOKENS: [" + near.join(", ") + "]")
  raise ParseError(msg + " at token " + _i.val.to_string())
}

// ==================== Parsing Entry ====================

///|
fn parse(
  stream : TokenStream,
  filter_tags~ : Map[String, String] = {},
  max_depth~ : Int32 = 256,
  enable_macros~ : Bool = true,
  enable_multi_template~ : Bool = true,
  enable_loop_controls~ : Bool = true,
) -> Template raise JinjaError {
  let tokens = stream.tokens
  let i : Cursor = { filter_tags, val: 0, spans: stream.spans, usage: None, }
  let len = tokens.length()
  try {
    validate_parse_depth(tokens, max_depth, i)
    let tpl = parse_template(tokens, i, len)
    validate_control_flow(tpl.body, 0)
    validate_unique_blocks(tpl.body, tpl.blocks)
    validate_features(
      tpl, enable_macros, enable_multi_template, enable_loop_controls,
    )
    tpl
  } catch {
    ParseError(message) => {
      let span = stream.spans[if i.val < stream.spans.length() {
          i.val
        } else {
          stream.spans.length() - 1
        }]
      raise ParseError(message + span.location())
    }
    error => raise error
  }
}

///|
fn validate_features(
  template : Template,
  enable_macros : Bool,
  enable_multi_template : Bool,
  enable_loop_controls : Bool,
) -> Unit raise JinjaError {
  if !enable_multi_template && template.parent is Some(_) {
    raise ParseError("Template inheritance is disabled")
  }
  validate_node_features(
    template.body,
    enable_macros,
    enable_multi_template,
    enable_loop_controls,
  )
}

///|
fn validate_node_features(
  nodes : Array[Expr],
  enable_macros : Bool,
  enable_multi_template : Bool,
  enable_loop_controls : Bool,
) -> Unit raise JinjaError {
  for node in nodes {
    match node {
      MacroDef(_, _) | CallBlock(_, _) if !enable_macros =>
        raise ParseError("Macros are disabled")
      IncludeNode(_, _, _) | ImportNode(_, _, _) | FromImportNode(_, _, _) if !enable_multi_template =>
        raise ParseError("Multi-template features are disabled")
      Break | Continue if !enable_loop_controls =>
        raise ParseError("Loop controls are disabled")
      IfBlock(_, then_body, else_body) => {
        validate_node_features(
          then_body, enable_macros, enable_multi_template, enable_loop_controls,
        )
        validate_node_features(
          else_body, enable_macros, enable_multi_template, enable_loop_controls,
        )
      }
      ForBlock({ body, else_body, .. }) => {
        validate_node_features(
          body, enable_macros, enable_multi_template, enable_loop_controls,
        )
        validate_node_features(
          else_body, enable_macros, enable_multi_template, enable_loop_controls,
        )
      }
      BlockNode(_, { body, .. })
      | WithBlock(_, body)
      | Capture(_, _, body)
      | Autoescape(_, body)
      | MacroDef(_, { body, .. })
      | CallBlock(_, { body, .. }) =>
        validate_node_features(
          body, enable_macros, enable_multi_template, enable_loop_controls,
        )
      _ => ()
    }
  }
}

///|
fn validate_parse_depth(
  tokens : Array[Token],
  max_depth : Int32,
  cursor : Cursor,
) -> Unit raise JinjaError {
  if max_depth <= 0 {
    raise ParseError("Parser nesting limit must be positive")
  }
  // Each frame remembers its parent's depth. Sibling arguments share a budget.
  let blocks : Array[Int32] = []
  let expressions : Array[Int32] = []
  let mut depth = 0
  for index, token in tokens {
    match token {
      BlockStart => {
        depth = 0
        match peek(tokens, index + 1) {
          Identifier(
            "if"
            | "for"
            | "with"
            | "block"
            | "macro"
            | "call"
            | "filter"
            | "autoescape",
          ) => blocks.push(blocks.last().unwrap_or(0) + 1)
          Identifier("set") if peek(tokens, index + 3)
            is (BlockEnd | Operator("|")) =>
            blocks.push(blocks.last().unwrap_or(0) + 1)
          Identifier("elif") if !blocks.is_empty() =>
            blocks[blocks.length() - 1] += 1
          Identifier(
            "endif"
            | "endfor"
            | "endwith"
            | "endblock"
            | "endmacro"
            | "endcall"
            | "endfilter"
            | "endautoescape"
            | "endset",
          ) => ignore(blocks.pop())
          _ => ()
        }
      }
      VarStart => depth = 0
      Delimiter('(' | '[' | '{') => {
        // A postfix index or call stays in the tree after its delimiter closes.
        if index > 0 {
          match (token, tokens[index - 1]) {
            (Delimiter('['), Identifier(_) | StringLiteral(_) | Delimiter('}'))
            | (Delimiter('[' | '('), Delimiter(')' | ']')) => depth += 1
            _ => ()
          }
        }
        expressions.push(depth)
        depth += 1
      }
      Delimiter(')' | ']' | '}') => depth = expressions.pop().unwrap_or(0)
      Delimiter(',') => depth = expressions.last().unwrap_or(-1) + 1
      Operator(_) | Identifier("if" | "is" | "in") | Delimiter('.') =>
        depth += 1
      _ => ()
    }
    if depth > max_depth || blocks.last().unwrap_or(0) > max_depth {
      cursor.val = index
      raise ParseError("Template parser nesting limit exceeded")
    }
  }
}

///|
fn parse_template(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Template raise JinjaError {
  let mut parent : Expr? = None
  let parsed = parse_expr_list(tokens, i, len)
  guard peek(tokens, i.val) is EOF else {
    raise ParseError("Unexpected block terminator at template top level")
  }
  let prefix : Array[Expr] = []
  let body : Array[Expr] = []
  let setup : Array[Expr] = []
  for node in parsed {
    match node {
      ExtendsNode(name) =>
        match parent {
          Some(_) => raise ParseError("A template can only extend one parent")
          None => {
            parent = Some(name)
            prefix.append(body)
          }
        }
      _ => {
        if parent is Some(_) &&
          node
          is (SetStmt(_, _)
          | Unpack(_, _)
          | SetAttribute(_, _, _)
          | Capture(Some(_), _, _)
          | MacroDef(_, _)
          | ImportNode(_, _, _)
          | FromImportNode(_, _, _)) {
          setup.push(node)
        }
        body.push(node)
      }
    }
  }
  { parent, prefix, setup, body, blocks: Map([]), }
}

///|
fn parse_extends_header(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2
  let parent = parse_expr(tokens, i, len)
  expect_block_end(tokens, i, "Expected '%}' after extends")
  parent
}

// ==================== Core Helpers ====================

///|
fn peek(tokens : Array[Token], i : Int32) -> Token {
  if i < tokens.length() {
    tokens[i]
  } else {
    EOF
  }
}

///|
fn advance(i : Cursor) -> Unit {
  i.val += 1
}

///|
fn is_delim(tok : Token, ch : Char) -> Bool {
  match tok {
    Delimiter(c) => c == ch
    _ => false
  }
}

///|
fn expect_delim(
  tokens : Array[Token],
  i : Cursor,
  ch : Char,
  what : String,
) -> Unit raise JinjaError {
  if i.val >= tokens.length() || !is_delim(tokens[i.val], ch) {
    raise ParseError(what)
  }
  i.val += 1
}

// ==================== Value Conversion ====================

///|
fn to_value_from_token_lit(lit : String) -> Value raise JinjaError {
  match lit {
    "true" => BoolValue(true)
    "false" => BoolValue(false)
    "null" => Null
    _ => {
      let clean = lit.replace_all(old="_", new="")
      let radix = match clean[:clean.length().min(2)].to_owned().to_lower() {
        "0x" => 16
        "0b" => 2
        "0o" => 8
        _ => 10
      }
      if radix == 10 &&
        (clean.contains(".") || clean.contains("e") || clean.contains("E")) {
        let n = @string.parse_double(clean[:]) catch {
          _ => raise ParseError("Invalid numeric literal")
        }
        return DoubleValue(n)
      }
      let start = if radix == 10 { 0 } else { 2 }
      let parsed = parse_whole(clean[start:], radix) catch {
        _ => raise ParseError("Integer size limit exceeded")
      }
      guard parsed is Some(v) else {
        raise ParseError("Invalid integer literal")
      }
      v
    }
  }
}

// ==================== Expression Parsers ====================

///|
fn parse_expr(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  let value = parse_binary_expr(tokens, i, len, 1)
  match peek(tokens, i.val) {
    Identifier("if") => {
      i.val += 1
      let condition = parse_binary_expr(tokens, i, len, 1)
      let fallback = match peek(tokens, i.val) {
        Identifier("else") => {
          i.val += 1
          Some(parse_expr(tokens, i, len))
        }
        _ => None
      }
      Conditional(value, condition, fallback)
    }
    _ => value
  }
}

///|
fn parse_tuple(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  let first = parse_expr(tokens, i, len)
  if !is_delim(peek(tokens, i.val), ',') {
    return first
  }
  let fields = [first]
  while is_delim(peek(tokens, i.val), ',') {
    i.val += 1
    if peek(tokens, i.val) is (BlockEnd | VarEnd | Delimiter(')')) {
      break
    }
    fields.push(parse_expr(tokens, i, len))
  }
  TupleLiteral(fields)
}

///|
fn parse_binary_expr(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
  min_prec : Int32,
) -> Expr raise JinjaError {
  let mut left = if peek(tokens, i.val) is Operator("not") {
    i.val += 1
    // Comparisons belong to the operand of 'not', but 'and' and 'or' do not.
    Unary(UnOp::Not, parse_binary_expr(tokens, i, len, precedence(And) + 1))
  } else {
    let operand = parse_unary_or_primary(tokens, i, len)
    parse_filters(tokens, i, len, operand)
  }
  while true {
    let tok = peek(tokens, i.val)
    match tok {
      Identifier("is") => {
        i.val += 1
        let negated = match peek(tokens, i.val) {
          Operator("not") => {
            i.val += 1
            true
          }
          _ => false
        }
        let name = match peek(tokens, i.val) {
          Identifier(name) | Literal("true" | "false" as name) => {
            i.val += 1
            extension_name(tokens, i, name)
          }
          _ => raise ParseError("Expected test name after 'is'")
        }
        let args = if is_delim(peek(tokens, i.val), '(') {
          parse_call_args(tokens, i, len)
        } else {
          match peek(tokens, i.val) {
            Identifier(
              "if"
              | "else"
              | "is"
              | "in"
              | "recursive"
              | "with"
              | "without"
              | "ignore"
              | "as"
              | "import",
            ) => []
            Identifier(_)
            | Literal(_)
            | StringLiteral(_)
            | Delimiter('[' | '{') =>
              [Argument::Positional(parse_unary_or_primary(tokens, i, len))]
            _ => []
          }
        }
        left = parse_filters(
          tokens,
          i,
          len,
          TestCall(left, name, negated, args),
        )
      }
      Identifier("in") => {
        if 50 < min_prec {
          break
        }
        i.val += 1
        let right = parse_binary_expr(tokens, i, len, 51)
        left = Binary(left, BinOp::In, right)
      }
      Operator("not") =>
        match peek(tokens, i.val + 1) {
          Identifier("in") => {
            if 50 < min_prec {
              break
            }
            i.val += 2
            let right = parse_binary_expr(tokens, i, len, 51)
            left = Binary(left, BinOp::NotIn, right)
          }
          _ => break
        }
      Operator(op_str) => {
        let maybe = op_to_binop(op_str)
        match maybe {
          None => break
          Some(binop) => {
            let prec = precedence(binop)
            if prec < min_prec {
              break
            }
            advance(i)
            let right = parse_binary_expr(tokens, i, len, prec + 1)
            left = Expr::Binary(left, binop, right)
          }
        }
      }
      _ => break
    }
  }
  return left
}

///|
fn parse_unary_or_primary(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  match peek(tokens, i.val) {
    Operator("-") => {
      i.val += 1
      Expr::Unary(UnOp::Neg, parse_unary_or_primary(tokens, i, len))
    }
    Operator("+") => {
      i.val += 1
      Expr::Unary(UnOp::Pos, parse_unary_or_primary(tokens, i, len))
    }
    _ => {
      let mut base = parse_primary(tokens, i, len)
      while true {
        match peek(tokens, i.val) {
          Delimiter('.') => {
            base = match peek(tokens, i.val + 1) {
              Identifier(key) => Attribute(base, key)
              Literal(index) if index.iter().all(c => c.is_ascii_digit()) =>
                Index(base, Literal(to_value_from_token_lit(index)))
              _ => raise ParseError("Expected attribute name or index")
            }
            i.val += 2
          }
          Delimiter('(') => {
            let args = parse_call_args(tokens, i, len)
            base = Invoke(base, args)
          }
          Delimiter('[') => {
            i.val += 1
            let start = if is_delim(peek(tokens, i.val), ':') {
              None
            } else {
              Some(parse_expr(tokens, i, len))
            }
            if is_delim(peek(tokens, i.val), ':') {
              i.val += 1
              let stop = if peek(tokens, i.val) is Delimiter(':' | ']') {
                None
              } else {
                Some(parse_expr(tokens, i, len))
              }
              let mut step = None
              if is_delim(peek(tokens, i.val), ':') {
                i.val += 1
                if !is_delim(peek(tokens, i.val), ']') {
                  step = Some(parse_expr(tokens, i, len))
                }
              }
              base = Slice(base, start, stop, step)
            } else {
              guard start is Some(key) else {
                raise ParseError("Expected index")
              }
              base = Index(base, key)
            }
            expect_delim(tokens, i, ']', "Expected ']' to close index")
          }
          _ => break
        }
      }
      base
    }
  }
}

///|
fn parse_call_args(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Array[Argument] raise JinjaError {
  expect_delim(tokens, i, '(', "Expected '(' before arguments")
  let args = []
  let names : @hashset.HashSet[String] = @hashset.HashSet([])
  let mut spread = false
  let mut keywords = false
  while !is_delim(peek(tokens, i.val), ')') {
    if keywords {
      raise ParseError("No arguments may follow **kwargs")
    }
    match (peek(tokens, i.val), peek(tokens, i.val + 1)) {
      (Operator("*"), _) => {
        if spread {
          raise ParseError("Duplicate argument expansion")
        }
        spread = true
        i.val += 1
        args.push(Argument::Spread(parse_expr(tokens, i, len)))
      }
      (Operator("**"), _) => {
        keywords = true
        i.val += 1
        args.push(SpreadKeywords(parse_expr(tokens, i, len)))
      }
      (Identifier(name), Operator("=")) => {
        if !names.insert_and_check(name) {
          raise ParseError("Duplicate keyword argument: " + name)
        }
        i.val += 2
        args.push(Named(name, parse_expr(tokens, i, len)))
      }
      _ => {
        if spread || !names.is_empty() {
          raise ParseError(
            "Positional arguments cannot follow keyword arguments or *args",
          )
        }
        args.push(Positional(parse_expr(tokens, i, len)))
      }
    }
    if !is_delim(peek(tokens, i.val), ',') {
      break
    }
    i.val += 1
  }
  expect_delim(tokens, i, ')', "Expected ')' to close argument list")
  args
}

///|
fn parse_filters(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
  base : Expr,
) -> Expr raise JinjaError {
  let mut value = base
  while peek(tokens, i.val) is Operator("|") {
    value = FilterChain(value, parse_filter_calls(tokens, i, len, false))
    while is_delim(peek(tokens, i.val), '(') {
      let args = parse_call_args(tokens, i, len)
      value = Invoke(value, args)
    }
  }
  value
}

///|
fn extension_name(
  tokens : Array[Token],
  i : Cursor,
  first : String,
) -> String raise JinjaError {
  let parts = [first]
  while is_delim(peek(tokens, i.val), '.') {
    i.val += 1
    guard peek(tokens, i.val) is Identifier(name) else {
      raise ParseError("Expected extension name after '.'")
    }
    parts.push(name)
    i.val += 1
  }
  parts.join(".")
}

///|
fn parse_filter_calls(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
  block : Bool,
) -> Array[Call] raise JinjaError {
  let filters : Array[Call] = []
  while (block && filters.is_empty()) || peek(tokens, i.val) is Operator("|") {
    if !block || !filters.is_empty() {
      i.val += 1
    }
    guard peek(tokens, i.val) is Identifier(name) else {
      raise ParseError("Expected filter name after '|'")
    }
    i.val += 1
    let name = extension_name(tokens, i, name)
    let args = if is_delim(peek(tokens, i.val), '(') {
      parse_call_args(tokens, i, len)
    } else {
      []
    }
    filters.push({ name, args, })
  }
  filters
}

///|
fn parse_primary(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  let tok = peek(tokens, i.val)
  match tok {
    Text(s) => {
      i.val += 1
      TextNode(s)
    }
    Identifier("none" | "None") => {
      i.val += 1
      Literal(Null)
    }
    Identifier("True" | "False" as flag) => {
      i.val += 1
      Literal(BoolValue(flag == "True"))
    }
    Identifier(first) => {
      if i.usage is Some(usage) {
        match first {
          "caller" => usage.caller = true
          "varargs" => usage.varargs = true
          "kwargs" => usage.kwargs = true
          _ => ()
        }
      }
      i.val += 1
      let parts : Array[String] = []
      parts.push(first)
      while i.val + 1 < len {
        if is_delim(tokens[i.val], '.') {
          match tokens[i.val + 1] {
            Identifier(seg) => {
              i.val += 2
              parts.push(seg)
              continue
            }
            _ => break
          }
        }
        break
      }
      if is_delim(peek(tokens, i.val), '(') {
        let args = parse_call_args(tokens, i, len)
        return Expr::FunctionCall({ name: parts.join("."), args, })
      }
      let a : VarPath = { parts, }
      Expr::Var(a)
    }
    Literal(raw) => {
      i.val += 1
      let v = to_value_from_token_lit(raw)
      Expr::Literal(v)
    }
    StringLiteral(value) => {
      i.val += 1
      if peek(tokens, i.val) is StringLiteral(_) {
        let out = StringBuilder()
        out.write_string(value)
        while peek(tokens, i.val) is StringLiteral(next) {
          out.write_string(next)
          i.val += 1
        }
        return Literal(StrValue(out.to_string()))
      }
      Expr::Literal(StrValue(value))
    }
    Delimiter('[') => {
      i.val += 1
      let values : Array[Expr] = []
      while !is_delim(peek(tokens, i.val), ']') {
        values.push(parse_expr(tokens, i, len))
        if is_delim(peek(tokens, i.val), ',') {
          i.val += 1
          if is_delim(peek(tokens, i.val), ']') {
            break
          }
        } else {
          break
        }
      }
      expect_delim(tokens, i, ']', "Expected ']' to close list literal")
      Expr::ListLiteral(values)
    }
    Delimiter('{') => {
      i.val += 1
      let entries : Array[(String, Expr)] = []
      while !is_delim(peek(tokens, i.val), '}') {
        let key = match peek(tokens, i.val) {
          StringLiteral(key) | Identifier(key) => {
            i.val += 1
            key
          }
          _ => raise ParseError("Expected string or identifier map key")
        }
        expect_delim(tokens, i, ':', "Expected ':' after map key")
        entries.push((key, parse_expr(tokens, i, len)))
        if is_delim(peek(tokens, i.val), ',') {
          i.val += 1
          if is_delim(peek(tokens, i.val), '}') {
            break
          }
        } else {
          break
        }
      }
      expect_delim(tokens, i, '}', "Expected '}' to close map literal")
      Expr::MapLiteral(entries)
    }
    Delimiter('(') => {
      i.val += 1
      let e = if is_delim(peek(tokens, i.val), ')') {
        Expr::TupleLiteral([])
      } else {
        parse_tuple(tokens, i, len)
      }
      expect_delim(tokens, i, ')', "Expected ')'")
      e
    }
    _ => raise ParseError("Unsupported token in primary")
  }
}

// ==================== Expression Lists ====================

///|
//fn debug_token_at(tokens : Array[Token], len : Int, idx : Int) -> String {
//  if idx < 0 || idx >= len {
//    "<out-of-range>"
//  } else {
//    token_to_string(tokens[idx])
//  }
//}

///|
fn parse_expr_list(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Array[Expr] raise JinjaError {
  let out : Array[Expr] = []
  while i.val < len {
    let cur = tokens[i.val]
    match cur {
      EOF => return out
      VarStart => {
        let start = i.spans[i.val]
        i.val += 1
        let e = parse_tuple(tokens, i, len)
        if i.val >= len || !is_var_end(tokens[i.val]) {
          raise ParseError("Expected '}}' to close variable tag")
        }
        let end = i.spans[i.val]
        i.val += 1
        out.push(
          Output(e, {
            ..start,
            end: end.end,
            end_line: end.end_line,
            end_column: end.end_column,
          }),
        )
      }
      BlockStart => {
        // lookahead：这些交给外层块解析器处理
        if i.val + 1 < len {
          match tokens[i.val + 1] {
            Identifier(id) =>
              if id == "endif" ||
                id == "endfor" ||
                id == "endwith" ||
                id == "endblock" ||
                id == "endmacro" ||
                id == "endcall" ||
                id == "endset" ||
                id == "endfilter" ||
                id == "endautoescape" ||
                id == "else" ||
                id == "elif" {
                return out
              }
            _ => ()
          }
        }
        if i.val + 1 >= len {
          raise ParseError("Unexpected EOF inside block")
        }
        match tokens[i.val + 1] {
          Identifier(id) =>
            if id == "if" {
              let e = parse_if_block(tokens, i, len)
              out.push(e)
            } else if id == "for" {
              let e = parse_for_block(tokens, i, len)
              out.push(e)
            } else if id == "with" {
              let e = parse_with_block(tokens, i, len)
              out.push(e)
            } else if id == "include" {
              let e = parse_include(tokens, i, len)
              out.push(e)
            } else if id == "block" {
              let e = parse_block(tokens, i, len)
              out.push(e)
            } else if id == "set" {
              let e = parse_set_block(tokens, i, len)
              out.push(e)
            } else if id == "filter" {
              i.val += 2
              out.push(parse_capture(tokens, i, len, None))
            } else if id == "autoescape" {
              i.val += 2
              let expr = parse_expr(tokens, i, len)
              expect_block_end(tokens, i, "Expected end of autoescape header")
              let body = parse_expr_list(tokens, i, len)
              parse_end_tag(tokens, i, "endautoescape")
              out.push(Autoescape(expr, body))
            } else if id == "macro" {
              out.push(parse_macro_block(tokens, i, len))
            } else if id == "call" {
              out.push(parse_call_block(tokens, i, len))
            } else if id == "import" {
              out.push(parse_import(tokens, i, len))
            } else if id == "from" {
              out.push(parse_from_import(tokens, i, len))
            } else if id == "extends" {
              out.push(ExtendsNode(parse_extends_header(tokens, i, len)))
            } else if id == "break" {
              // 期望：BlockStart, Identifier("break"), BlockEnd
              i.val += 1 // {%
              i.val += 1 // break
              if i.val >= len || !is_block_end(tokens[i.val]) {
                raise ParseError("Expected '%}' after break")
              }
              i.val += 1
              out.push(Expr::Break)
            } else if id == "continue" {
              i.val += 1 // {%
              i.val += 1 // continue
              if i.val >= len || !is_block_end(tokens[i.val]) {
                raise ParseError("Expected '%}' after continue")
              }
              i.val += 1
              out.push(Expr::Continue)
            } else if id == "do" {
              i.val += 2
              out.push(Do(parse_expr(tokens, i, len)))
              expect_block_end(tokens, i, "Expected end of do tag")
            } else if i.filter_tags.get(id) is Some(name) {
              let span = i.spans[i.val]
              i.val += 2
              let expr = parse_expr(tokens, i, len)
              expect_block_end(tokens, i, "Expected end of filter tag")
              out.push(Output(FilterChain(expr, [{ name, args: [], }]), span))
            } else {
              raise ParseError("Unknown block tag")
            }
          _ => raise ParseError("Expected block identifier after '{%'")
        }
      }
      _ => {
        let e = parse_primary(tokens, i, len)
        out.push(e)
      }
    }
  }
  out
}

// ==================== Block Parsers ====================

///|
fn parse_if_block(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  // 进入 "{% if"
  match tokens[i.val] {
    BlockStart => i.val += 1
    _ => ignore(parse_fail(i, tokens, len, "Expected '{%' before if"))
  }
  match tokens[i.val] {
    Identifier(id) => {
      if id != "if" {
        ignore(parse_fail(i, tokens, len, "Expected 'if'"))
      }
      i.val += 1
    }
    _ => ignore(parse_fail(i, tokens, len, "Expected 'if'"))
  }
  let cond = parse_expr(tokens, i, len)
  if i.val >= len || !is_block_end(tokens[i.val]) {
    ignore(parse_fail(i, tokens, len, "Expected '%}' after if condition"))
  }
  i.val += 1
  let then_body = parse_expr_list(tokens, i, len)
  let else_body = parse_if_remainder(tokens, i, len)

  // 结束：endif
  match tokens[i.val] {
    BlockStart => i.val += 1
    _ => ignore(parse_fail(i, tokens, len, "Expected '{%' before endif"))
  }
  match tokens[i.val] {
    Identifier(id) => {
      if id != "endif" {
        ignore(parse_fail(i, tokens, len, "Expected 'endif'"))
      }
      i.val += 1
    }
    _ => ignore(parse_fail(i, tokens, len, "Expected 'endif'"))
  }
  if i.val >= len || !is_block_end(tokens[i.val]) {
    ignore(parse_fail(i, tokens, len, "Expected '%}' after endif"))
  }
  i.val += 1
  Expr::IfBlock(cond, then_body, else_body)
}

///|
fn parse_if_remainder(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Array[Expr] raise JinjaError {
  if i.val + 1 >= len || !is_block_start(tokens[i.val]) {
    return []
  }
  match tokens[i.val + 1] {
    Identifier("else") => {
      i.val += 2
      if i.val >= len || !is_block_end(tokens[i.val]) {
        ignore(parse_fail(i, tokens, len, "Expected '%}' after else"))
      }
      i.val += 1
      parse_expr_list(tokens, i, len)
    }
    Identifier("elif") => {
      i.val += 2
      let cond = parse_expr(tokens, i, len)
      if i.val >= len || !is_block_end(tokens[i.val]) {
        ignore(parse_fail(i, tokens, len, "Expected '%}' after elif condition"))
      }
      i.val += 1
      let body = parse_expr_list(tokens, i, len)
      let remainder = parse_if_remainder(tokens, i, len)
      [Expr::IfBlock(cond, body, remainder)]
    }
    _ => []
  }
}

///|
fn parse_targets(
  tokens : Array[Token],
  i : Cursor,
) -> Array[String] raise JinjaError {
  let grouped = is_delim(peek(tokens, i.val), '(')
  if grouped {
    i.val += 1
  }
  let names = []
  while true {
    guard peek(tokens, i.val) is Identifier(name) else {
      raise ParseError("Expected variable name")
    }
    if name is ("True" | "False" | "None" | "none") {
      raise ParseError("Cannot assign to " + name)
    }
    names.push(name)
    i.val += 1
    if !is_delim(peek(tokens, i.val), ',') {
      break
    }
    i.val += 1
  }
  if grouped {
    expect_delim(tokens, i, ')', "Expected closing parenthesis")
  }
  names
}

///|
fn parse_for_block(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  match tokens[i.val] {
    BlockStart => i.val += 1
    _ => ignore(parse_fail(i, tokens, len, "Expected '{%' before for"))
  }
  match tokens[i.val] {
    Identifier(id) => {
      if id != "for" {
        ignore(parse_fail(i, tokens, len, "Expected 'for'"))
      }
      i.val += 1
    }
    _ => ignore(parse_fail(i, tokens, len, "Expected 'for'"))
  }
  let names = parse_targets(tokens, i)
  if names.contains("loop") {
    raise ParseError("Cannot assign to loop")
  }
  guard peek(tokens, i.val) is Identifier("in") else {
    raise ParseError("Expected 'in' in for")
  }
  i.val += 1
  let iterable = parse_binary_expr(tokens, i, len, 1)
  let predicate = if peek(tokens, i.val) is Identifier("if") {
    i.val += 1
    Some(parse_expr(tokens, i, len))
  } else {
    None
  }
  let recursive = peek(tokens, i.val) is Identifier("recursive")
  if recursive {
    i.val += 1
  }
  if i.val >= len || !is_block_end(tokens[i.val]) {
    ignore(parse_fail(i, tokens, len, "Expected '%}' after for header"))
  }
  i.val += 1

  let body = parse_expr_list(tokens, i, len)
  let mut else_body : Array[Expr] = []
  if i.val + 1 < len && is_block_start(tokens[i.val]) {
    match tokens[i.val + 1] {
      Identifier("else") => {
        i.val += 2
        if i.val >= len || !is_block_end(tokens[i.val]) {
          ignore(parse_fail(i, tokens, len, "Expected '%}' after else"))
        }
        i.val += 1
        else_body = parse_expr_list(tokens, i, len)
      }
      _ => ()
    }
  }

  // "{% endfor %}"
  match tokens[i.val] {
    BlockStart => i.val += 1
    _ => ignore(parse_fail(i, tokens, len, "Expected '{%' before endfor"))
  }
  match tokens[i.val] {
    Identifier(id) => {
      if id != "endfor" {
        ignore(parse_fail(i, tokens, len, "Expected 'endfor'"))
      }
      i.val += 1
    }
    _ => ignore(parse_fail(i, tokens, len, "Expected 'endfor'"))
  }
  if i.val >= len || !is_block_end(tokens[i.val]) {
    ignore(parse_fail(i, tokens, len, "Expected '%}' after endfor"))
  }
  i.val += 1
  ForBlock({ names, iterable, predicate, body, else_body, recursive, })
}

///|
fn parse_context_flag(
  tokens : Array[Token],
  i : Cursor,
  default : Bool,
) -> Bool raise JinjaError {
  guard peek(tokens, i.val) is Identifier("with" | "without" as mode) else {
    return default
  }
  guard peek(tokens, i.val + 1) is Identifier("context") else {
    raise ParseError("Expected 'context' after " + mode)
  }
  i.val += 2
  mode == "with"
}

///|
fn parse_include(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2
  let filename = parse_expr(tokens, i, len)
  let optional = peek(tokens, i.val) is Identifier("ignore")
  if optional {
    guard peek(tokens, i.val + 1) is Identifier("missing") else {
      raise ParseError("Expected 'missing' after 'ignore'")
    }
    i.val += 2
  }
  let with_context = parse_context_flag(tokens, i, true)
  expect_block_end(tokens, i, "Expected '%}' after include")
  Expr::IncludeNode(filename, with_context, optional)
}

///|
fn parse_block(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2
  guard peek(tokens, i.val) is Identifier(name) else {
    raise ParseError("Expected block name")
  }
  i.val += 1
  let scoped = peek(tokens, i.val) is Identifier("scoped")
  if scoped {
    i.val += 1
  }
  let required = peek(tokens, i.val) is Identifier("required")
  if required {
    i.val += 1
  }
  expect_block_end(tokens, i, "Expected '%}' after block")
  let body = parse_expr_list(tokens, i, len)
  if required &&
    !body.all(node => {
      node is TextNode(s) && s.iter().all(c => c.is_whitespace())
    }) {
    raise ParseError("Required blocks may contain only whitespace or comments")
  }
  parse_end_tag(tokens, i, "endblock", label=name)
  Expr::BlockNode(name, { body, scoped, required, })
}

///|
fn parse_set_block(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2
  let names = parse_targets(tokens, i)
  if names.length() > 1 {
    guard peek(tokens, i.val) is Operator("=") else {
      raise ParseError("Expected '=' after variable names")
    }
    i.val += 1
    let tuple = parse_tuple(tokens, i, len)
    expect_block_end(tokens, i, "Expected '%}' after set")
    return Unpack(names, tuple)
  }
  let name = names[0]
  if peek(tokens, i.val) is (BlockEnd | Operator("|")) {
    return parse_capture(tokens, i, len, Some(name))
  }
  let attribute = if is_delim(peek(tokens, i.val), '.') {
    guard peek(tokens, i.val + 1) is Identifier(field) else {
      raise ParseError("Expected namespace field")
    }
    i.val += 2
    Some(field)
  } else {
    None
  }
  guard peek(tokens, i.val) is Operator("=") else {
    raise ParseError("Expected '=' after var name")
  }
  i.val += 1
  let value = parse_tuple(tokens, i, len)
  expect_block_end(tokens, i, "Expected '%}' after set")
  match attribute {
    Some(field) => SetAttribute(name, field, value)
    None => SetStmt(name, value)
  }
}

///|
fn parse_capture(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
  name : String?,
) -> Expr raise JinjaError {
  let calls = parse_filter_calls(tokens, i, len, name is None)
  expect_block_end(tokens, i, "Expected '%}' before capture")
  let body = parse_expr_list(tokens, i, len)
  parse_end_tag(tokens, i, if name is None { "endfilter" } else { "endset" })
  Capture(name, calls, body)
}

///|
fn parse_with_block(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  // "{% with"
  match tokens[i.val] {
    BlockStart => i.val += 1
    _ => raise ParseError("Expected '{%' before with")
  }
  match tokens[i.val] {
    Identifier(id) => {
      if id != "with" {
        raise ParseError("Expected 'with'")
      }
      i.val += 1
    }
    _ => raise ParseError("Expected 'with'")
  }
  let assigns : Map[String, Expr] = Map([])
  while true {
    // name
    let name = match tokens[i.val] {
      Identifier(n) => {
        i.val += 1
        n
      }
      _ => raise ParseError("Expected var name in 'with'")
    }
    // "="
    match tokens[i.val] {
      Operator(op) => {
        if op != "=" {
          raise ParseError("Expected '=' after var name")
        }
        i.val += 1
      }
      _ => raise ParseError("Expected '=' after var name")
    }
    // value expr
    let value = parse_expr(tokens, i, len)
    assigns[name] = value

    // ',' 继续，或 '%}' 结束
    if i.val < len {
      match tokens[i.val] {
        Delimiter(',') => {
          i.val += 1
          continue
        }
        BlockEnd => {
          i.val += 1
          break
        }
        _ => raise ParseError("Expected ',' or '%}' in with")
      }
    } else {
      raise ParseError("Unexpected EOF in with")
    }
  }
  let body = parse_expr_list(tokens, i, len)

  // "{% endwith %}"
  match tokens[i.val] {
    BlockStart => i.val += 1
    _ => raise ParseError("Expected '{%' before endwith")
  }
  match tokens[i.val] {
    Identifier(id) => {
      if id != "endwith" {
        raise ParseError("Expected 'endwith'")
      }
      i.val += 1
    }
    _ => raise ParseError("Expected 'endwith'")
  }
  if i.val >= len || !is_block_end(tokens[i.val]) {
    raise ParseError("Expected '%}' after endwith")
  }
  i.val += 1
  Expr::WithBlock(assigns, body)
}

///|
fn expect_block_end(
  tokens : Array[Token],
  i : Cursor,
  message : String,
) -> Unit raise JinjaError {
  match peek(tokens, i.val) {
    BlockEnd => i.val += 1
    _ => raise ParseError(message)
  }
}

///|
fn parse_end_tag(
  tokens : Array[Token],
  i : Cursor,
  name : String,
  label? : String,
) -> Unit raise JinjaError {
  match peek(tokens, i.val) {
    BlockStart => i.val += 1
    _ => raise ParseError("Expected '{%' before " + name)
  }
  match peek(tokens, i.val) {
    Identifier(actual) if actual == name => i.val += 1
    _ => raise ParseError("Expected '" + name + "'")
  }
  if label is Some(expected) && peek(tokens, i.val) is Identifier(actual) {
    if actual != expected {
      raise ParseError("Expected endblock " + expected)
    }
    i.val += 1
  }
  expect_block_end(tokens, i, "Expected '%}' after " + name)
}

///|
fn parse_macro_block(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2 // BlockStart, macro
  let name = match peek(tokens, i.val) {
    Identifier(name) => {
      i.val += 1
      name
    }
    _ => raise ParseError("Expected macro name")
  }
  let params = parse_params(tokens, i, len)
  MacroDef(name, parse_macro_body(tokens, i, len, params, "endmacro"))
}

///|
fn parse_params(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Array[MacroParam] raise JinjaError {
  expect_delim(tokens, i, '(', "Expected '(' after macro name")
  let params : Array[MacroParam] = []
  let param_names : Map[String, Bool] = Map([])
  let mut saw_default = false
  if !is_delim(peek(tokens, i.val), ')') {
    while true {
      let param_name = match peek(tokens, i.val) {
        Identifier(name) => {
          i.val += 1
          name
        }
        _ => raise ParseError("Expected macro parameter")
      }
      if param_names.contains(param_name) {
        raise ParseError("Duplicate macro parameter: " + param_name)
      }
      param_names[param_name] = true
      let default = match peek(tokens, i.val) {
        Operator("=") => {
          i.val += 1
          saw_default = true
          Some(parse_expr(tokens, i, len))
        }
        _ => {
          if saw_default {
            raise ParseError(
              "Required macro parameters cannot follow default parameters",
            )
          }
          None
        }
      }
      params.push({ name: param_name, default, })
      match peek(tokens, i.val) {
        Delimiter(',') => i.val += 1
        Delimiter(')') => break
        _ => raise ParseError("Expected ',' or ')' in macro parameters")
      }
    }
  }
  expect_delim(tokens, i, ')', "Expected ')' after macro parameters")
  params
}

///|
fn parse_macro_body(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
  params : Array[MacroParam],
  end_tag : String,
) -> MacroBody raise JinjaError {
  expect_block_end(tokens, i, "Expected '%}' before macro body")
  let outer = i.usage
  let usage : MacroUsage = { varargs: false, kwargs: false, caller: false, }
  i.usage = Some(usage)
  let body = parse_expr_list(tokens, i, len)
  i.usage = outer
  for p in params {
    match p.name {
      "varargs" => usage.varargs = false
      "kwargs" => usage.kwargs = false
      "caller" => usage.caller = false
      _ => ()
    }
  }
  parse_end_tag(tokens, i, end_tag)
  { params, body, usage, }
}

///|
fn parse_call_block(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2
  let params = if is_delim(peek(tokens, i.val), '(') {
    parse_params(tokens, i, len)
  } else {
    []
  }
  guard parse_expr(tokens, i, len) is FunctionCall(call) else {
    raise ParseError("call expects a macro invocation")
  }
  CallBlock(call, parse_macro_body(tokens, i, len, params, "endcall"))
}

///|
fn parse_import_alias(
  tokens : Array[Token],
  i : Cursor,
) -> String raise JinjaError {
  guard peek(tokens, i.val) is Identifier("as") &&
    peek(tokens, i.val + 1) is Identifier(local_name) else {
    raise ParseError("Expected 'as' and an alias")
  }
  i.val += 2
  local_name
}

///|
fn parse_import(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2
  let filename = parse_expr(tokens, i, len)
  let local_name = parse_import_alias(tokens, i)
  let with_context = parse_context_flag(tokens, i, false)
  expect_block_end(tokens, i, "Expected '%}' after import")
  ImportNode(filename, local_name, with_context)
}

///|
fn parse_from_import(
  tokens : Array[Token],
  i : Cursor,
  len : Int32,
) -> Expr raise JinjaError {
  i.val += 2
  let filename = parse_expr(tokens, i, len)
  guard peek(tokens, i.val) is Identifier("import") else {
    raise ParseError("Expected 'import' after template name")
  }
  i.val += 1
  let names = []
  while true {
    guard peek(tokens, i.val) is Identifier(name) else {
      raise ParseError("Expected name in from import")
    }
    i.val += 1
    let local_name = if peek(tokens, i.val) is Identifier("as") {
      parse_import_alias(tokens, i)
    } else {
      name
    }
    names.push((name, local_name))
    if !is_delim(peek(tokens, i.val), ',') {
      break
    }
    i.val += 1
  }
  let with_context = parse_context_flag(tokens, i, false)
  expect_block_end(tokens, i, "Expected '%}' after from import")
  FromImportNode(filename, names, with_context)
}

///|
fn validate_control_flow(
  nodes : Array[Expr],
  loop_depth : Int32,
) -> Unit raise JinjaError {
  for node in nodes {
    match node {
      Break | Continue if loop_depth == 0 =>
        raise ParseError("break and continue are only valid inside a for loop")
      IfBlock(_, then_body, else_body) => {
        validate_control_flow(then_body, loop_depth)
        validate_control_flow(else_body, loop_depth)
      }
      ForBlock({ body, else_body, .. }) => {
        validate_control_flow(body, loop_depth + 1)
        validate_control_flow(else_body, loop_depth)
      }
      BlockNode(_, { body, .. })
      | WithBlock(_, body)
      | Capture(_, _, body)
      | Autoescape(_, body) => validate_control_flow(body, loop_depth)
      MacroDef(_, { body, .. }) | CallBlock(_, { body, .. }) =>
        validate_control_flow(body, 0)
      ExtendsNode(_) =>
        raise ParseError("extends is only valid at template top level")
      _ => ()
    }
  }
}

///|
fn validate_unique_blocks(
  nodes : Array[Expr],
  names : Map[String, BlockSpec],
) -> Unit raise JinjaError {
  for node in nodes {
    match node {
      BlockNode(name, block) => {
        if names.contains(name) {
          raise ParseError("Duplicate block: " + name)
        }
        names[name] = block
        validate_unique_blocks(block.body, names)
      }
      IfBlock(_, then_body, else_body) => {
        validate_unique_blocks(then_body, names)
        validate_unique_blocks(else_body, names)
      }
      ForBlock({ body, else_body, .. }) => {
        validate_unique_blocks(body, names)
        validate_unique_blocks(else_body, names)
      }
      WithBlock(_, body)
      | Capture(_, _, body)
      | Autoescape(_, body)
      | MacroDef(_, { body, .. })
      | CallBlock(_, { body, .. }) => validate_unique_blocks(body, names)
      _ => ()
    }
  }
}
