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
    Undefined | ObjectValue(SilentUndefined) =>
      if json {
        raise RenderError("Undefined JSON value")
      } else if depth > 0 {
        self.add("Undefined")
      }
    Null => self.add(if json { "null" } else { "None" })
    BoolValue(b) =>
      self.add(if json { b.to_string() } else if b { "True" } else { "False" })
    IntValue(i) => self.add(i.to_string())
    DoubleValue(n) if json && !n.is_finite() =>
      self.add(
        if n.is_nan() {
          "NaN"
        } else if n < 0.0 {
          "-Infinity"
        } else {
          "Infinity"
        },
      )
    DoubleValue(n) => self.add(float_text(n))
    ObjectValue(Wide(n)) => self.add(n.to_string())
    ObjectValue(Decimal(_)) if json =>
      raise RenderError("TypeError: Decimal is not JSON serializable")
    ObjectValue(Decimal(q)) if depth > 0 || pretty =>
      self.add("Decimal('" + q.to_sci_string() + "')")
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
    ObjectValue(Tuple(items, kind)) if !json => {
      if kind is DecimalTuple {
        self.add("DecimalTuple")
      }
      self.put('(')
      for i, item in items {
        if i > 0 {
          self.add(", ")
        }
        if kind is DecimalTuple {
          self.add(
            match i {
              0 => "sign="
              1 => "digits="
              _ => "exponent="
            },
          )
        }
        self.serialize(item, false, None, depth + 1, pretty~)
      }
      if items.length() == 1 {
        self.put(',')
      }
      self.put(')')
    }
    ObjectValue(Tuple(items, _)) =>
      self.serialize(ListValue(items), true, indent, depth)
    ObjectValue(_) if json =>
      raise RenderError("Template object cannot be serialized to JSON")
    ObjectValue(obj) =>
      self.add(
        match obj {
          Record(r) => r.display
          Wide(n) => n.to_string()
          DecimalContext(_) => "<decimal.Context>"
          Decimal(q) => q.to_sci_string()
          SilentUndefined => ""
          FunctionRef(name) => "<function " + name + ">"
          Method(_, name) => "<method " + name + ">"
          Cycler(_, _) => "<cycler>"
          Joiner(_, _) => "<joiner>"
          Tuple(_, _) => "<tuple>"
          Module(_) => "<module>"
          Macro(h) => "<Macro '" + h.name + "'>"
          Loop(info, index) => "<LoopContext \{index+1}/\{info.items.length()}>"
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
