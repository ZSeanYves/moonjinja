///|
fn Environment::install_text_filters(self : Environment) -> Unit {
  self.builtin("center", [("width", IntValue(80))], (state, v, args) => {
    guard args[0] is IntValue(width) else {
      raise RenderError("Expected integer width argument")
    }
    let limit = state.options.max_output_size
    let text = render_text(v, false, limit)
    let size = text.char_length()
    if width <= size {
      return text_like(v, text)
    }
    let pad = width - size
    let left = pad / 2 + (pad & width & 1)
    let buf = TextBuffer::new(limit)
    buf.reserve(pad)
    buf.out.write_string(" ".repeat(left))
    buf.add(text)
    buf.out.write_string(" ".repeat(pad - left))
    text_like(v, buf.out.to_string())
  })
  self.builtin(
    "indent",
    [
      ("width", IntValue(4)),
      ("first", BoolValue(false)),
      ("blank", BoolValue(false)),
    ],
    builtin_indent,
  )
  self.builtin(
    "truncate",
    [
      ("length", IntValue(255)),
      ("killwords", BoolValue(false)),
      ("end", StrValue("...")),
      ("leeway", Null),
    ],
    builtin_truncate,
  )
  self.builtin(
    "wordwrap",
    [
      ("width", IntValue(79)),
      ("break_long_words", BoolValue(true)),
      ("wrapstring", Null),
      ("break_on_hyphens", BoolValue(true)),
    ],
    builtin_wordwrap,
  )
  self.builtin("striptags", [], (state, v, _) => {
    StrValue(strip_tags(render_text(v, false, state.options.max_output_size)))
  })
  self.builtin("pprint", [], (state, v, _) => {
    let buf = TextBuffer::new(state.options.max_output_size)
    buf.pprint(v, 0, 1, 0)
    StrValue(buf.out.to_string())
  })
}

///|
fn text_like(value : Value, text : String) -> Value {
  if value is SafeStr(_) {
    SafeStr(text)
  } else {
    StrValue(text)
  }
}

///|
fn strip_tags(text : String) -> String {
  let out = StringBuilder()
  let mut rest = text[:]
  while rest.split_once("<") is Some((head, after)) {
    let comment = after.has_prefix("!--")
    let body = if comment { after[3:] } else { after }
    guard body.split_once(if comment { "-->" } else { ">" }) is Some((_, tail)) else {
      break
    }
    out.write_view(head)
    rest = tail
  }
  out.write_view(rest)
  let normalized = StringBuilder()
  let mut space = false
  for c in out.to_string() {
    if c.is_whitespace() {
      space = true
    } else {
      if space && !normalized.is_empty() {
        normalized.write_char(' ')
      }
      normalized.write_char(c)
      space = false
    }
  }
  @html_escape.unescape(normalized.to_string())
}

///|
fn normalize_lines(text : String) -> String {
  if !text.contains("\r") {
    return text
  }
  text.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n")
}

///|
fn builtin_indent(
  state : EngineState,
  v : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  guard v.as_string() is Some(text) else {
    raise RenderError("indent expects a string argument")
  }
  let limit = state.options.max_output_size
  let indent = match args[0] {
    IntValue(n) => {
      if n > limit {
        raise RenderError("Template output size limit exceeded")
      }
      " ".repeat(n.max(0))
    }
    StrValue(_) | SafeStr(_) => render_text(args[0], v is SafeStr(_), limit)
    _ => raise RenderError("Invalid indent width argument")
  }
  let buf = TextBuffer::new(limit)
  let mut first = true
  for line in normalize_lines(text).split("\n") {
    if !first {
      buf.put('\n')
    }
    if (if first {
        is_truthy(args[1])
      } else {
        !line.is_empty() || is_truthy(args[2])
      }) {
      buf.add(indent)
    }
    buf.add(line.to_owned())
    first = false
  }
  text_like(v, buf.out.to_string())
}

///|
fn builtin_truncate(
  state : EngineState,
  v : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  let leeway = if args[3] is Null { 5 } else { args[3].as_int().unwrap_or(-1) }
  guard v.as_string() is Some(text) &&
    args[0] is IntValue(length) &&
    args[2].as_string() is Some(end) &&
    length >= end.char_length() &&
    leeway >= 0 else {
    raise RenderError("Invalid truncate arguments")
  }
  if text.char_length() - length <= leeway {
    return v
  }
  let offset = text.offset_of_nth_char(length - end.char_length()).unwrap_or(0)
  let mut prefix = text[:offset]
  if !is_truthy(args[1]) && prefix.rev_split_once(" ") is Some((before, _)) {
    prefix = before
  }
  let buf = TextBuffer::new(state.options.max_output_size)
  buf.add(prefix.to_owned())
  buf.add(render_text(args[2], v is SafeStr(_), buf.remaining))
  text_like(v, buf.out.to_string())
}

///|
fn builtin_wordwrap(
  state : EngineState,
  v : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  guard v.as_string() is Some(text) && args[0] is IntValue(width) && width > 0 else {
    raise RenderError("Invalid wordwrap width argument")
  }
  let separator = match args[2] {
    Null => "\n"
    StrValue(s) | SafeStr(s) => s
    _ => raise RenderError("Invalid wrapstring argument")
  }
  let buf = TextBuffer::new(state.options.max_output_size)
  let lines = normalize_lines(text)
  let mut first = true
  let mut rest = lines[:]
  while !rest.is_empty() {
    if !first {
      buf.add(separator)
    }
    first = false
    let line = match rest.split_once("\n") {
      Some((line, tail)) => {
        rest = tail
        line
      }
      None => {
        let line = rest
        rest = ""
        line
      }
    }
    wrap_line(
      buf,
      line.to_owned().to_array(),
      width,
      is_truthy(args[1]),
      separator,
      is_truthy(args[3]),
    )
  }
  StrValue(buf.out.to_string())
}

///|
/// Keep pending whitespace separate so a line break can drop it.
fn wrap_line(
  buf : TextBuffer,
  chars : Array[Char],
  width : Int32,
  split_words : Bool,
  separator : String,
  hyphens : Bool,
) -> Unit raise JinjaError {
  let mut used = 0
  let mut i = 0
  while i < chars.length() {
    let gap = i
    while i < chars.length() && is_ws(chars[i]) {
      i += 1
    }
    if i == chars.length() {
      break
    }
    let mut start = i
    while i < chars.length() && !is_ws(chars[i]) {
      i += 1
      if hyphens &&
        chars[i - 1] == '-' &&
        i - start >= 3 &&
        i < chars.length() &&
        !is_ws(chars[i]) {
        break
      }
    }
    let spaces = start - gap
    let size = i - start
    if i - gap > width - used &&
      (size <= width || !split_words || spaces >= width - used) {
      if used > 0 {
        buf.add(separator)
        used = 0
      }
    } else {
      for _ in 0..<spaces {
        buf.put(' ')
      }
      used += spaces
    }
    while start < i {
      if used >= width {
        buf.add(separator)
        used = 0
      }
      let n = if split_words {
        (i - start).min(width - used)
      } else {
        i - start
      }
      for j in start..<(start + n) {
        buf.put(chars[j])
      }
      used += n
      start += n
    }
  }
}
