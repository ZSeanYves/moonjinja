// Token types used by the lexer

///|
priv enum Token {
  Text(String) // Plain text
  VarStart
  VarEnd
  BlockStart
  BlockEnd
  Identifier(String) // Keywords or variable names
  StringLiteral(String)
  Literal(String) // Numeric, boolean, or null literal
  Operator(String) // Operators: ==, +, -, etc.
  Delimiter(Char) // Symbols: (, ), :, ., ,
  EOF // End of input
}

///|
priv struct TokenStream {
  tokens : Array[Token]
  spans : Array[SourceSpan]
}

///|
priv struct NamedBlockTag {
  next_index : Int32
}

///|
// All whitespace decisions use the original source, including comments
// and raw text. Tokens retain their original byte and line positions.
fn text_end(
  chars : Array[Char],
  start : Int32,
  stop : Int32,
  options : RenderOptions,
) -> Int32 {
  let mut end = stop
  if stop == chars.length() {
    if !options.keep_trailing_newline && end > start {
      if chars[end - 1] == '\n' {
        end -= 1
        if end > start && chars[end - 1] == '\r' {
          end -= 1
        }
      } else if chars[end - 1] == '\r' {
        end -= 1
      }
    }
    return end
  }
  let marker = chars.get(stop + 2)
  if marker == Some('-') {
    while end > start && chars[end - 1].is_whitespace() {
      end -= 1
    }
  } else if options.lstrip_blocks &&
    chars[stop + 1] != '{' &&
    marker != Some('+') {
    while end > start && chars[end - 1] is (' ' | '\t') {
      end -= 1
    }
    if end > 0 && !(chars[end - 1] is ('\n' | '\r')) {
      return stop
    }
  }
  end
}

///|
fn after_tag(chars : Array[Char], end : Int32, trim : Bool) -> Int32 {
  let marker = chars[end - 3]
  let mut i = end
  if marker == '-' {
    while i < chars.length() && chars[i].is_whitespace() {
      i += 1
    }
  } else if trim && marker != '+' {
    if chars.get(i) == Some('\r') {
      i += 1
    }
    if chars.get(i) == Some('\n') {
      i += 1
    }
  }
  i
}

///|
fn tokenize(
  source : String,
  options : RenderOptions,
) -> TokenStream raise JinjaError {
  let tokens : Ref[Array[Token]] = Ref([])
  let starts : Ref[Array[Int32]] = Ref([])
  let ends : Ref[Array[Int32]] = Ref([])
  let chars = source.to_array()
  let i = Ref(0)
  let len = chars.length()
  while i.val < len {
    let start = i.val
    while i.val < len &&
          !(chars[i.val] == '{' && chars.get(i.val + 1) is Some('{' | '%' | '#')) {
      i.val += 1
    }
    if i.val > start {
      let end = text_end(chars, start, i.val, options)
      if end > start {
        push_token(
          tokens,
          starts,
          ends,
          Text(normalize_lines(String::from_array(chars[start:end]))),
          start,
          end,
        )
      }
    }
    if i.val == len {
      break
    }
    let tag = i.val
    let kind = chars[tag + 1]
    i.val += if chars.get(tag + 2) is Some('-' | '+') { 3 } else { 2 }
    if kind == '#' {
      while i.val + 1 < len && !(chars[i.val] == '#' && chars[i.val + 1] == '}') {
        i.val += 1
      }
      if i.val + 1 >= len {
        raise LexerError(
          lexer_message(chars, tag, "Unterminated comment block"),
        )
      }
      i.val = after_tag(chars, i.val + 2, options.trim_blocks)
      continue
    }
    if kind == '%' && match_named_block_tag(chars, tag, "raw") is Some(opening) {
      guard find_named_block_tag(chars, opening.next_index, "endraw")
        is Some((content_end, closing)) else {
        raise LexerError(lexer_message(chars, tag, "Unterminated raw block"))
      }
      let begin = after_tag(chars, opening.next_index, false).min(content_end)
      let end = text_end(chars, begin, content_end, options)
      push_token(
        tokens,
        starts,
        ends,
        Text(normalize_lines(String::from_array(chars[begin:end]))),
        tag,
        closing.next_index,
      )
      i.val = after_tag(chars, closing.next_index, options.trim_blocks)
      continue
    }
    let block = kind == '%'
    push_token(
      tokens,
      starts,
      ends,
      if block {
        BlockStart
      } else {
        VarStart
      },
      tag,
      i.val,
    )
    parse_tag_content(chars, i, tokens, starts, ends, block)
    i.val = after_tag(chars, i.val, block && options.trim_blocks)
  }
  push_token(tokens, starts, ends, EOF, len, len)
  {
    tokens: tokens.val,
    spans: build_source_spans(chars, starts.val, ends.val),
  }
}

///|
fn push_token(
  tokens : Ref[Array[Token]],
  starts : Ref[Array[Int32]],
  ends : Ref[Array[Int32]],
  token : Token,
  start : Int32,
  end : Int32,
) -> Unit {
  tokens.val.push(token)
  starts.val.push(start)
  ends.val.push(end)
}

///|
fn build_source_spans(
  chars : Array[Char],
  starts : Array[Int32],
  ends : Array[Int32],
) -> Array[SourceSpan] {
  // Tokens are emitted in source order. Track positions in one pass, without
  // three per-character arrays for long text sections.
  let mut pos = 0
  let mut bytes = 0
  let mut line = 1
  let mut column = 1
  let advance_to = fn(stop : Int32) {
    while pos < stop {
      let c = chars[pos]
      bytes += utf8_char_size(c)
      if c == '\r' || c == '\n' {
        if c != '\n' || pos == 0 || chars[pos - 1] != '\r' {
          line += 1
        }
        column = 1
      } else {
        column += 1
      }
      pos += 1
    }
  }
  Array::makei(starts.length(), i => {
    advance_to(starts[i])
    let (start, row, col) = (bytes, line, column)
    advance_to(ends[i])
    {
      start,
      end: bytes,
      line: row,
      column: col,
      end_line: line,
      end_column: column,
    }
  })
}

///|
fn utf8_char_size(char : Char) -> Int32 {
  let codepoint = char.to_int()
  if codepoint <= 0x7f {
    1
  } else if codepoint <= 0x7ff {
    2
  } else if codepoint <= 0xffff {
    3
  } else {
    4
  }
}

///|
fn is_tag_ws(char : Char) -> Bool {
  char == ' ' || char == '\t' || char == '\n' || char == '\r'
}

///|
/// Returns the first character after a simple `{% name %}` tag.
fn match_named_block_tag(
  chars : Array[Char],
  start : Int32,
  name : String,
) -> NamedBlockTag? {
  if start + 1 >= chars.length() ||
    chars[start] != '{' ||
    chars[start + 1] != '%' {
    return None
  }
  let mut index = start + 2
  if chars.get(index) is Some('-' | '+') {
    index += 1
  }
  while index < chars.length() && is_tag_ws(chars[index]) {
    index += 1
  }
  let name_chars = name.to_array()
  for char in name_chars {
    if index >= chars.length() || chars[index] != char {
      return None
    }
    index += 1
  }
  while index < chars.length() && is_tag_ws(chars[index]) {
    index += 1
  }
  if chars.get(index) == Some('-') ||
    (name == "endraw" && chars.get(index) == Some('+')) {
    index += 1
  }
  if index + 1 < chars.length() &&
    chars[index] == '%' &&
    chars[index + 1] == '}' {
    Some({ next_index: index + 2, })
  } else {
    None
  }
}

///|
fn find_named_block_tag(
  chars : Array[Char],
  start : Int32,
  name : String,
) -> (Int32, NamedBlockTag)? {
  let mut index = start
  while index + 1 < chars.length() {
    if chars[index] == '{' && chars[index + 1] == '%' {
      match match_named_block_tag(chars, index, name) {
        Some(tag) => return Some((index, tag))
        None => ()
      }
    }
    index += 1
  }
  None
}

// 通用的 block / expression 内容解析函数

///|
fn parse_tag_content(
  chars : Array[Char],
  i : Ref[Int32],
  tokens : Ref[Array[Token]],
  starts : Ref[Array[Int32]],
  ends : Ref[Array[Int32]],
  block : Bool,
) -> Unit raise JinjaError {
  let len = chars.length()
  let mut map_depth = 0
  while i.val < len {
    // 跳过空白字符
    while i.val < len && chars[i.val].is_whitespace() {
      i.val += 1
    }
    if i.val >= len {
      break
    }

    let suffix = if chars[i.val] == '-' || (block && chars[i.val] == '+') {
      i.val + 1
    } else {
      i.val
    }
    if map_depth == 0 &&
      suffix + 1 < len &&
      chars[suffix] == (if block { '%' } else { '}' }) &&
      chars[suffix + 1] == '}' {
      push_token(
        tokens,
        starts,
        ends,
        if block {
          BlockEnd
        } else {
          VarEnd
        },
        i.val,
        suffix + 2,
      )
      i.val = suffix + 2
      return
    }
    let c = chars[i.val]
    match c {
      // 标识符
      _ if c == '_' ||
        c.is_ascii_alphabetic() ||
        (!c.is_ascii() && @ucd.is_xid_start(c)) => {
        let token_start = i.val
        let (ident, next_i) = parse_identifier(chars, i.val)
        if ident == "and" || ident == "or" || ident == "not" {
          push_token(tokens, starts, ends, Operator(ident), token_start, next_i)
        } else if ident == "true" || ident == "false" || ident == "null" {
          push_token(tokens, starts, ends, Literal(ident), token_start, next_i)
        } else {
          push_token(
            tokens,
            starts,
            ends,
            Identifier(ident),
            token_start,
            next_i,
          )
        }
        i.val = next_i
      }

      // 字面量（字符串或数字）
      '0'..<='9' | '"' | '\'' => {
        let token_start = i.val
        let (lit, next_i, is_string) = parse_literal(chars, i.val)
        push_token(
          tokens,
          starts,
          ends,
          if is_string {
            StringLiteral(lit)
          } else {
            Literal(lit)
          },
          token_start,
          next_i,
        )
        i.val = next_i
      }

      // 操作符
      '=' | '!' | '<' | '>' | '+' | '-' | '*' | '/' | '%' | '|' | '~' => {
        let token_start = i.val
        let (op, next_i) = parse_operator(chars, i.val)
        push_token(tokens, starts, ends, Operator(op), token_start, next_i)
        i.val = next_i
      }

      // 符号
      '(' | ')' | '[' | ']' | '{' | '}' | ':' | '.' | ',' => {
        if c == '{' {
          map_depth += 1
        }
        if c == '}' && map_depth > 0 {
          map_depth -= 1
        }
        push_token(tokens, starts, ends, Delimiter(c), i.val, i.val + 1)
        i.val += 1
      }

      // 其他非法字符
      _ =>
        raise LexerError(
          lexer_message(chars, i.val, "Unexpected character in tag"),
        )
    }
  }
  raise LexerError(lexer_message(chars, i.val, "Unterminated tag content"))
}

///|
fn lexer_message(
  chars : Array[Char],
  index : Int32,
  message : String,
) -> String {
  let mut line = 1
  let mut column = 1
  let stop = if index < chars.length() { index } else { chars.length() }
  for offset in 0..<stop {
    if chars[offset] is ('\r' | '\n') {
      if chars[offset] != '\n' || offset == 0 || chars[offset - 1] != '\r' {
        line += 1
      }
      column = 1
    } else {
      column += 1
    }
  }
  let byte_offset = @utf8.encode(String::from_array(chars[:stop].to_owned())).length()
  message +
  " at " +
  line.to_string() +
  ":" +
  column.to_string() +
  " (bytes " +
  byte_offset.to_string() +
  ".." +
  byte_offset.to_string() +
  ")"
}

///|
fn parse_identifier(
  chars : Array[Char],
  i : Int32,
) -> (String, Int32) raise JinjaError {
  let mut j = i
  let len = chars.length()
  if j >= len {
    raise LexerError(
      lexer_message(
        chars, i, "Unexpected end of input while parsing identifier",
      ),
    )
  }
  while j < len &&
        (
          chars[j] == '_' ||
          chars[j].is_ascii_alphabetic() ||
          chars[j].is_ascii_digit() ||
          (!chars[j].is_ascii() && @ucd.is_xid_continue(chars[j]))
        ) {
    j += 1
  }
  return (String::from_array(chars[i:j]), j)
}

///|
fn digit_run(chars : Array[Char], start : Int32) -> Int32 {
  let mut end = start
  while end < chars.length() && chars[end].is_ascii_digit() {
    end += 1
    if chars.get(end) == Some('_') &&
      chars.get(end + 1) is Some(c) &&
      c.is_ascii_digit() {
      end += 1
    }
  }
  end
}

///|
fn parse_literal(
  chars : Array[Char],
  i : Int32,
) -> (String, Int32, Bool) raise JinjaError {
  let len = chars.length()
  let mut j = i
  let s : Array[Char] = []
  if j >= len {
    raise LexerError(
      lexer_message(chars, i, "Unexpected end of input while parsing literal"),
    )
  }

  // 字符串字面量
  if chars[j] == '"' || chars[j] == '\'' {
    let quote = chars[j]
    j += 1
    while j < len {
      if chars[j] == '\\' && j + 1 < len {
        let kind = chars[j + 1]
        if kind is ('x' | 'u' | 'U') {
          let digits = match kind {
            'x' => 2
            'u' => 4
            _ => 8
          }
          let end = j + 2 + digits
          guard end <= len &&
            chars[j + 2:end].iter().all(c => c.is_ascii_hexdigit()) else {
            raise LexerError(
              lexer_message(chars, j, "Invalid character escape"),
            )
          }
          let code = @string.parse_int(
            String::from_array(chars[j + 2:end])[:],
            radix=16,
          ) catch {
            _ =>
              raise LexerError(
                lexer_message(chars, j, "Invalid character escape"),
              )
          }
          guard code.to_char() is Some(c) else {
            raise LexerError(
              lexer_message(chars, j, "Invalid Unicode codepoint"),
            )
          }
          s.push(c)
          j = end
          continue
        }
        let escaped = match kind {
          'a' => '\u0007'
          'v' => '\u000b'
          'b' => '\u0008'
          'f' => '\u000c'
          'n' => '\n'
          'r' => '\r'
          't' => '\t'
          '\\' => '\\'
          '"' => '"'
          '\'' => '\''
          other => {
            s.push('\\')
            other
          }
        }
        s.push(escaped)
        j += 2
      } else if chars[j] == quote {
        return (String::from_array(s), j + 1, true)
      } else {
        s.push(chars[j])
        j += 1
      }
    }
    raise LexerError(lexer_message(chars, j, "Unterminated string literal"))
  }

  if chars[i] == '0' &&
    chars.get(i + 1) is Some('x' | 'X' | 'b' | 'B' | 'o' | 'O') {
    j = i + 2
    while j < len && (chars[j].is_ascii_hexdigit() || chars[j] == '_') {
      j += 1
    }
  } else {
    j = digit_run(chars, i)
    if i == 0 || chars[i - 1] != '.' {
      if j + 1 < len && chars[j] == '.' && chars[j + 1].is_ascii_digit() {
        j = digit_run(chars, j + 1)
      }
      if chars.get(j) is Some('e' | 'E') {
        let exp = j + (if chars.get(j + 1) is Some('+' | '-') { 2 } else { 1 })
        let end = digit_run(chars, exp)
        if end > exp {
          j = end
        }
      }
    }
  }
  (String::from_array(chars[i:j]), j, false)
}

///|
fn parse_operator(
  chars : Array[Char],
  i : Int32,
) -> (String, Int32) raise JinjaError {
  let len = chars.length()
  if i >= len {
    raise LexerError(
      lexer_message(chars, i, "Unexpected end of input while parsing operator"),
    )
  }

  // 两字符操作符
  if i + 1 < len {
    let two = String::from_array([chars[i], chars[i + 1]])
    if ["==", "!=", ">=", "<=", "//", "**"].contains(two) {
      return (two, i + 2)
    }
  }

  // 单字符操作符
  return (chars[i].to_string(), i + 1)
}
