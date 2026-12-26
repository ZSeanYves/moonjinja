///|
fn Environment::install_web_filters(self : Environment) -> Unit {
  self.builtin("urlencode", [], builtin_urlencode)
  self.builtin("xmlattr", [("autospace", BoolValue(true))], builtin_xmlattr)
  self.builtin(
    "urlize",
    [
      ("trim_url_limit", Null),
      ("nofollow", BoolValue(false)),
      ("target", Null),
      ("rel", Null),
      ("extra_schemes", Null),
    ],
    builtin_urlize,
  )
}

///|
fn TextBuffer::quote_url(
  self : TextBuffer,
  text : String,
  query : Bool,
) -> Unit raise JinjaError {
  let digits = "0123456789ABCDEF"
  for byte in @utf8.encode(text) {
    let b = byte.to_int()
    let c = b.unsafe_to_char()
    if c.is_ascii_alphabetic() ||
      c.is_ascii_digit() ||
      c is ('_' | '.' | '~' | '-') ||
      (!query && c == '/') {
      self.put(c)
    } else if query && c == ' ' {
      self.put('+')
    } else {
      self.put('%')
      self.put(digits[b >> 4].to_int().unsafe_to_char())
      self.put(digits[b & 15].to_int().unsafe_to_char())
    }
  }
}

///|
fn builtin_urlencode(
  state : EngineState,
  v : Value,
  _args : Array[Value],
) -> Value raise JinjaError {
  let limit = state.options.max_output_size
  let buf = TextBuffer::new(limit)
  let pair = fn(key : Value, value : Value) raise JinjaError {
    state.consume(1)
    if !buf.out.is_empty() {
      buf.put('&')
    }
    buf.quote_url(render_text(key, false, limit), true)
    buf.put('=')
    buf.quote_url(render_text(value, false, limit), true)
  }
  match v {
    MapValue(entries) =>
      for key, value in entries {
        pair(StrValue(key), value)
      }
    ListValue(items) =>
      for item in items {
        guard iterable_items(item, state) is [key, value] else {
          raise RenderError("urlencode expects pairs")
        }
        pair(key, value)
      }
    _ => buf.quote_url(render_text(v, false, limit), false)
  }
  StrValue(buf.out.to_string())
}

///|
fn builtin_xmlattr(
  state : EngineState,
  v : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  guard v is MapValue(entries) else {
    raise RenderError("xmlattr expects a map argument")
  }
  state.consume(entries.length())
  let buf = TextBuffer::new(state.options.max_output_size)
  for key, value in entries {
    if value is (Null | Undefined) {
      continue
    }
    if key.iter().any(c => c.is_whitespace() || c is ('/' | '>' | '=')) {
      raise RenderError("Invalid character in attribute name")
    }
    if !buf.out.is_empty() || is_truthy(args[0]) {
      buf.put(' ')
    }
    buf.escape(key)
    buf.add("=\"")
    buf.add(render_text(value, true, buf.remaining))
    buf.put('"')
  }
  let result = buf.out.to_string()
  if state.options.autoescape {
    SafeStr(result)
  } else {
    StrValue(result)
  }
}

///|
fn builtin_urlize(
  state : EngineState,
  v : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  let limit = state.options.max_output_size
  let trim = match args[0] {
    Null => None
    IntValue(n) => Some(n)
    _ => raise RenderError("Invalid trim_url_limit argument")
  }
  let rel : Map[String, Bool] = { "noopener": true }
  if is_truthy(args[1]) {
    rel["nofollow"] = true
  }
  if args[3].as_string() is Some(tokens) {
    check_text_size(tokens, limit)
    for token in re"[^[:space:]]+".find(tokens) {
      rel[token.content().to_owned()] = true
    }
  } else if !(args[3] is Null) {
    raise RenderError("Invalid rel argument")
  }
  let names = rel.keys().to_array()
  names.sort_by(compare_text)
  let attributes = TextBuffer::new(limit)
  attributes.add(" rel=\"")
  attributes.escape(names.join(" "))
  attributes.put('"')
  if is_truthy(args[2]) {
    attributes.add(" target=\"")
    attributes.escape(render_text(args[2], false, limit))
    attributes.put('"')
  }
  let attrs = attributes.out.to_string()
  let schemes : Map[String, Bool] = Map([])
  if !(args[4] is Null) {
    for scheme in iterable_items(args[4], state) {
      state.consume(1)
      guard scheme.as_string() is Some(s) &&
        re"^[[:word:].+\-]{2,}:/{0,2}$".execute(s) is Some(_) else {
        raise RenderError("Invalid extra_schemes argument")
      }
      if s.trim_end(chars=":/").to_owned().to_lower()
        is ("javascript" | "data" | "vbscript") {
        raise RenderError("Unsafe extra_schemes argument")
      }
      schemes[s] = true
    }
  }
  let buf = TextBuffer::new(limit)
  let escaped = render_text(v, true, limit)
  for part in re"[[:space:]]+|[^[:space:]]+".find(escaped) {
    let word = part.content()
    if word.iter().next() is Some(c) && c.is_whitespace() {
      buf.add(word.to_owned())
      continue
    }
    state.consume(1)
    let (head, middle, tail) = link_parts(word)
    buf.add(head.to_owned())
    write_link(buf, middle.to_owned(), attrs, trim, schemes)
    buf.add(tail.to_owned())
  }
  let result = buf.out.to_string()
  if state.options.autoescape {
    SafeStr(result)
  } else {
    StrValue(result)
  }
}

///|
fn link_parts(word : StringView) -> (StringView, StringView, StringView) {
  let mut start = 0
  let mut end = word.length()
  while start < end {
    let rest = word[start:]
    if rest.has_prefix("(") || rest.has_prefix("<") {
      start += 1
    } else if rest.has_prefix("&lt;") {
      start += 4
    } else {
      break
    }
  }
  while end > start {
    let part = word[start:end]
    if part.has_suffix(")") ||
      part.has_suffix(">") ||
      part.has_suffix(".") ||
      part.has_suffix(",") {
      end -= 1
    } else if part.has_suffix("&gt;") {
      end -= 4
    } else {
      break
    }
  }
  // Retain closing parentheses that belong to the URL itself.
  let mut balance = 0
  for c in word[start:end] {
    if c == '(' {
      balance += 1
    } else if c == ')' {
      balance -= 1
    }
  }
  while balance > 0 && word[end:].split_once(")") is Some((before, _)) {
    end += before.length() + 1
    balance -= 1
  }
  (word[:start], word[start:end], word[end:])
}

///|
fn write_link(
  buf : TextBuffer,
  word : String,
  attrs : String,
  trim : Int32?,
  schemes : Map[String, Bool],
) -> Unit raise JinjaError {
  let lower = word.to_lower()
  let web = re"^((https?://|www\.)([[:word:]%\-]+\.)*([a-z]{2,63}|xn--[[:word:]%]{2,59})|([[:word:]%\-]{2,63}\.)+(com|net|int|edu|gov|org|info|mil)|https?://([0-9]{1,3}(\.[0-9]{1,3}){3}|\[[0-9a-f:]+\]))(:[0-9]{1,5})?([/?#].*)?$".execute(
      lower,
    )
    is Some(_)
  if !web {
    let email = if word.has_prefix("mailto:") { word[7:] } else { word[:] }
    if !email.has_prefix("@") &&
      !email.has_prefix("www.") &&
      !email.contains(":") &&
      re"^[^[:space:]]+@[[:word:]][[:word:].\-]*\.[[:word:]]+$".execute(email)
      is Some(_) {
      buf.add("<a href=\"mailto:")
      buf.add(email.to_owned())
      buf.add("\">")
      buf.add(email.to_owned())
      buf.add("</a>")
      return
    }
    guard word.split_once(":") is Some((prefix, rest)) && !rest.is_empty() else {
      return buf.add(word)
    }
    let scheme = prefix.to_owned() + ":"
    if !(schemes.contains(scheme) ||
      (
        rest.has_prefix("/") &&
        rest.length() > 1 &&
        schemes.contains(scheme + "/")
      ) ||
      (
        rest.has_prefix("//") &&
        rest.length() > 2 &&
        schemes.contains(scheme + "//")
      )) {
      return buf.add(word)
    }
  }
  buf.add("<a href=\"")
  if web && !lower.has_prefix("http://") && !lower.has_prefix("https://") {
    buf.add("https://")
  }
  buf.add(word)
  buf.put('"')
  buf.add(attrs)
  buf.put('>')
  if web && trim is Some(n) && word.char_length() > n {
    let count = if n < 0 { (word.char_length() + n).max(0) } else { n }
    buf.add(word[:word.offset_of_nth_char(count).unwrap_or(0)].to_owned())
    buf.add("...")
  } else {
    buf.add(word)
  }
  buf.add("</a>")
}
