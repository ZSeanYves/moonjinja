///|
/// Limit intermediate results as well as the final sink.
priv struct TextBuffer {
  out : StringBuilder
  mut remaining : Int32
}

///|
fn TextBuffer::new(limit : Int32) -> TextBuffer {
  { out: StringBuilder(), remaining: limit, }
}

///|
fn TextBuffer::reserve(
  self : TextBuffer,
  size : Int32,
) -> Unit raise JinjaError {
  if size < 0 || size > self.remaining {
    raise RenderError("Template output size limit exceeded")
  }
  self.remaining -= size
}

///|
fn TextBuffer::add(self : TextBuffer, text : String) -> Unit raise JinjaError {
  self.reserve(utf8_length(text))
  self.out.write_string(text)
}

///|
fn TextBuffer::put(self : TextBuffer, c : Char) -> Unit raise JinjaError {
  self.reserve(utf8_char_size(c))
  self.out.write_char(c)
}

///|
fn TextBuffer::escape(
  self : TextBuffer,
  text : String,
) -> Unit raise JinjaError {
  for c in text {
    let entity = match c {
      '&' => "&amp;"
      '<' => "&lt;"
      '>' => "&gt;"
      '"' => "&#34;"
      '\'' => "&#39;"
      _ => {
        self.put(c)
        continue
      }
    }
    self.reserve(entity.length())
    self.out.write_string(entity)
  }
}

///|
fn TextBuffer::quoted(
  self : TextBuffer,
  text : String,
  json : Bool,
) -> Unit raise JinjaError {
  let quote = if json || (text.contains("'") && !text.contains("\"")) {
    '"'
  } else {
    '\''
  }
  self.put(quote)
  for c in text {
    match c {
      '\n' => self.add("\\n")
      '\r' => self.add("\\r")
      '\t' => self.add("\\t")
      '\u0008' if json => self.add("\\b")
      '\u000c' if json => self.add("\\f")
      _ if c == quote || c == '\\' => {
        self.put('\\')
        self.put(c)
      }
      _ if json &&
        (
          !c.is_ascii() ||
          c.is_control() ||
          c == '<' ||
          c == '>' ||
          c == '&' ||
          c == '\''
        ) => {
        let chars = c.to_string()
        for i in 0..<chars.length() {
          let hex = chars[i].to_int().to_string(radix=16)
          self.add("\\u" + "0".repeat(4 - hex.length()) + hex)
        }
      }
      _ if c.is_ascii_control() => {
        let hex = c.to_int().to_string(radix=16)
        self.add("\\x" + "0".repeat(2 - hex.length()) + hex)
      }
      _ => self.put(c)
    }
  }
  self.put(quote)
}

///|
fn TextBuffer::newline(
  self : TextBuffer,
  depth : Int32,
  indent : Int32?,
) -> Unit raise JinjaError {
  if indent is Some(width) {
    self.put('\n')
    if depth > 0 && width > self.remaining / depth {
      raise RenderError("Template output size limit exceeded")
    }
    self.add(" ".repeat(depth * width))
  }
}

///|
fn TextBuffer::serialize(
  self : TextBuffer,
  v : Value,
  json : Bool,
  indent : Int32?,
  depth : Int32,
  pretty~ : Bool = false,
) -> Unit raise JinjaError {
  if depth > 128 {
    raise RenderError("Value nesting limit exceeded")
  }
  match v {
    Undefined =>
      if json {
        raise RenderError("Undefined JSON value")
      } else if depth > 0 {
        self.add("Undefined")
      }
    Null => self.add(if json { "null" } else { "None" })
    BoolValue(b) =>
      self.add(if json { b.to_string() } else if b { "True" } else { "False" })
    IntValue(i) => self.add(i.to_string())
    DoubleValue(n) => {
      let text = n.to_string()
      self.add(text)
      if n.trunc() == n &&
        n >= @int.MIN_VALUE.to_double() &&
        n <= @int.MAX_VALUE.to_double() &&
        !text.contains(".") &&
        !text.contains("e") {
        self.add(".0")
      }
    }
    StrValue(s) | SafeStr(s) =>
      if json || depth > 0 {
        let markup = !json && v is SafeStr(_)
        if markup {
          self.add("Markup(")
        }
        self.quoted(s, json)
        if markup {
          self.put(')')
        }
      } else {
        self.add(s)
      }
    ObjectValue(Pair(a, b, _)) if !json => {
      self.put('(')
      self.serialize(a, false, None, depth + 1, pretty~)
      self.add(", ")
      self.serialize(b, false, None, depth + 1, pretty~)
      self.put(')')
    }
    ObjectValue(Pair(a, b, _)) =>
      self.serialize(ListValue([a, b]), true, indent, depth)
    ObjectValue(_) if json =>
      raise RenderError("Template object cannot be serialized to JSON")
    ObjectValue(obj) =>
      self.add(
        match obj {
          FunctionRef(name) => "<function " + name + ">"
          Method(_, name) => "<method " + name + ">"
          Cycler(_, _) => "<cycler>"
          Joiner(_, _) => "<joiner>"
          Pair(_, _, _) => "<pair>"
        },
      )
    ListValue(items) => {
      self.put('[')
      for i, item in items {
        if i > 0 {
          self.add(if indent is None { ", " } else { "," })
        }
        self.newline(depth + 1, indent)
        self.serialize(item, json, indent, depth + 1, pretty~)
      }
      if !items.is_empty() {
        self.newline(depth, indent)
      }
      self.put(']')
    }
    MapValue(entries) => {
      self.put('{')
      let keys = entries.keys().to_array()
      if json || pretty {
        keys.sort_by(compare_text)
      }
      for i, key in keys {
        if i > 0 {
          self.add(if indent is None { ", " } else { "," })
        }
        self.newline(depth + 1, indent)
        self.quoted(key, json)
        self.add(": ")
        self.serialize(entries[key], json, indent, depth + 1, pretty~)
      }
      if !keys.is_empty() {
        self.newline(depth, indent)
      }
      self.put('}')
    }
  }
}

///|
fn check_text_size(text : String, limit : Int32) -> Unit raise JinjaError {
  // Each UTF-16 code unit accounts for at most three UTF-8 bytes.
  if text.length() > limit ||
    (text.length() > limit / 3 && utf8_length(text) > limit) {
    raise RenderError("Template output size limit exceeded")
  }
}

///|
fn render_text(
  value : Value,
  escape : Bool,
  limit : Int32,
) -> String raise JinjaError {
  let text = match value {
    StrValue(s) | SafeStr(s) => s
    IntValue(n) => n.to_string()
    _ => {
      let buf = TextBuffer::new(limit)
      buf.serialize(value, false, None, 0)
      buf.out.to_string()
    }
  }
  if escape && !(value is SafeStr(_)) {
    let buf = TextBuffer::new(limit)
    buf.escape(text)
    buf.out.to_string()
  } else {
    check_text_size(text, limit)
    text
  }
}

///|
fn join_values(
  items : Array[Value],
  separator : Value,
  escape : Bool,
  limit : Int32,
) -> Value raise JinjaError {
  let markup = escape &&
    (separator is SafeStr(_) || items.any(item => item is SafeStr(_)))
  let buf = TextBuffer::new(limit)
  let sep = if items.length() > 1 {
    render_text(separator, markup, limit)
  } else {
    ""
  }
  for i, item in items {
    if i > 0 {
      buf.add(sep)
    }
    buf.add(render_text(item, markup, buf.remaining))
  }
  let text = buf.out.to_string()
  if markup {
    SafeStr(text)
  } else {
    StrValue(text)
  }
}

///|
fn builtin_format(
  state : EngineState,
  value : Value,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  guard value.as_string() is Some(pattern) else {
    raise RenderError("format expects a string")
  }
  if !args.is_empty() && !kwargs.is_empty() {
    raise RenderError("Cannot mix positional and keyword formatting")
  }
  let chars = pattern.to_array()
  let buf = TextBuffer::new(state.options.max_output_size)
  let mut i = 0
  let mut next = 0
  while i < chars.length() {
    let current = chars[i]
    i += 1
    if current != '%' {
      buf.put(current)
      continue
    }
    if chars.get(i) == Some('%') {
      buf.put('%')
      i += 1
      continue
    }
    let arg = if chars.get(i) == Some('(') {
      i += 1
      let start = i
      while i < chars.length() && chars[i] != ')' {
        i += 1
      }
      let key = String::from_array(chars[start:i].to_owned())
      guard kwargs.get(key) is Some(v) else {
        raise RenderError("Missing format key: " + key)
      }
      i += 1
      v
    } else {
      guard args.get(next) is Some(v) else {
        raise RenderError("Missing format argument")
      }
      next += 1
      v
    }
    let zero = chars.get(i) == Some('0')
    let mut width = 0
    while i < chars.length() && chars[i].is_ascii_digit() {
      let digit = chars[i].to_int() - 48
      if digit > buf.remaining || width > (buf.remaining - digit) / 10 {
        raise RenderError("Template output size limit exceeded")
      }
      width = width * 10 + digit
      i += 1
    }
    let text = match (chars.get(i), arg) {
      (Some('s'), _) => render_text(arg, value is SafeStr(_), buf.remaining)
      (Some('d' | 'i'), IntValue(n)) => n.to_string()
      _ => raise RenderError("Unsupported format conversion")
    }
    let padding = (width - text.char_length()).max(0)
    if zero && chars[i] != 's' {
      let negative = text.has_prefix("-")
      if negative {
        buf.put('-')
      }
      buf.add("0".repeat(padding))
      buf.add(if negative { text[1:].to_owned() } else { text })
    } else {
      buf.add(" ".repeat(padding))
      buf.add(text)
    }
    i += 1
  }
  if next != args.length() {
    raise RenderError("Too many format arguments")
  }
  let text = buf.out.to_string()
  if value is SafeStr(_) {
    SafeStr(text)
  } else {
    StrValue(text)
  }
}

///|
/// Try one Python-style line before expanding a container. Reserve space for
/// the comma or closing delimiters that its parent must append on that line.
fn TextBuffer::pprint(
  self : TextBuffer,
  v : Value,
  column : Int32,
  depth : Int32,
  suffix : Int32,
) -> Unit raise JinjaError {
  if depth > 128 {
    raise RenderError("Value nesting limit exceeded")
  }
  if !(v is (ListValue(_) | MapValue(_))) {
    return self.serialize(v, false, None, depth, pretty=true)
  }
  let available = 80 - column - suffix
  if available > 0 {
    let trial = TextBuffer::new((4 * available).min(self.remaining))
    try trial.serialize(v, false, None, depth, pretty=true) catch {
      RenderError(_) => ()
      e => raise e
    } noraise {
      _ => {
        let line = trial.out.to_string()
        if line.char_length() <= available {
          return self.add(line)
        }
      }
    }
  }
  let indent = column + 1
  let next = fn(index : Int32) raise JinjaError {
    if index > 0 {
      self.add(",\n")
      self.reserve(indent)
      self.out.write_string(" ".repeat(indent))
    }
  }
  match v {
    ListValue(items) => {
      self.put('[')
      for i, item in items {
        next(i)
        self.pprint(
          item,
          indent,
          depth + 1,
          if i + 1 == items.length() {
            suffix + 1
          } else {
            1
          },
        )
      }
      self.put(']')
    }
    MapValue(entries) => {
      let keys = entries.keys().to_array()
      keys.sort_by(compare_text)
      self.put('{')
      for i, key in keys {
        next(i)
        let quoted = TextBuffer::new(self.remaining)
        quoted.quoted(key, false)
        let text = quoted.out.to_string()
        self.add(text)
        self.add(": ")
        self.pprint(
          entries[key],
          indent + text.char_length() + 2,
          depth + 1,
          if i + 1 == keys.length() {
            suffix + 1
          } else {
            1
          },
        )
      }
      self.put('}')
    }
    _ => ()
  }
}
