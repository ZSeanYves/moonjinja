///|
fn case_test(text : String, upper : Bool) -> Bool {
  text == change_case(text, upper) && text != change_case(text, !upper)
}

///|
fn split_text(
  state : EngineState,
  base : Value,
  text : String,
  separator : String?,
  maxsplit : Int32,
) -> Value raise JinjaError {
  let parts = []
  let mut rest = text[:]
  while true {
    if separator is None {
      rest = rest.trim_start_by(c => c.is_whitespace())
      if rest.is_empty() {
        break
      }
    }
    state.consume(1)
    if parts.length() == maxsplit {
      parts.push(text_like(base, rest.to_owned()))
      break
    }
    if separator is Some(sep) {
      guard rest.split_once(sep) is Some((head, tail)) else {
        parts.push(text_like(base, rest.to_owned()))
        break
      }
      parts.push(text_like(base, head.to_owned()))
      rest = tail
    } else {
      let tail = rest.trim_start_by(c => !c.is_whitespace())
      parts.push(
        text_like(base, rest[:rest.length() - tail.length()].to_owned()),
      )
      rest = tail
    }
  }
  ListValue(parts)
}

///|
fn string_method(
  state : EngineState,
  base : Value,
  text : String,
  name : String,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  if name == "split" {
    let options = bind_options(
      name,
      [("sep", Null), ("maxsplit", IntValue(-1))],
      args,
      kwargs,
    )
    guard options is [sep, IntValue(n)] &&
      (sep is Null || (sep.as_string() is Some(s) && !s.is_empty())) else {
      raise RenderError(
        "Expected non-empty separator or none and integer maxsplit",
      )
    }
    return split_text(state, base, text, sep.as_string(), n)
  }
  if !kwargs.is_empty() {
    raise RenderError(name + " takes positional arguments")
  }
  match (name, args) {
    ("strip" | "lstrip" | "rstrip", [] | [_]) => {
      let chars = match args.get(0).unwrap_or(Null) {
        Null => None
        StrValue(s) | SafeStr(s) => Some(@hashset.from_iter(s.iter()))
        _ => raise RenderError("Expected strip characters")
      }
      let trim = fn(c : Char) {
        match chars {
          Some(set) => set.contains(c)
          None => c.is_whitespace()
        }
      }
      let result = match name {
        "lstrip" => text.trim_start_by(trim)
        "rstrip" => text.trim_end_by(trim)
        _ => text.trim_by(trim)
      }
      text_like(base, result.to_owned())
    }
    ("upper" | "lower", []) =>
      text_like(base, change_case(text, name == "upper"))
    ("startswith" | "endswith", [needle]) => {
      let candidates = match needle {
        ObjectValue(Tuple(items, _)) => items
        _ => [needle]
      }
      BoolValue(
        candidates.any(v => {
          state.consume(1)
          guard v.as_string() is Some(s) else {
            raise RenderError("Expected a string prefix or suffix")
          }
          if name == "startswith" {
            text.has_prefix(s)
          } else {
            text.has_suffix(s)
          }
        }),
      )
    }
    ("isspace", []) =>
      BoolValue(!text.is_empty() && text.iter().all(c => c.is_whitespace()))
    ("isalpha", []) =>
      BoolValue(
        !text.is_empty() &&
        text.iter().all(c => @ucd.general_category(c).group() is L),
      )
    ("isdigit", []) =>
      BoolValue(
        !text.is_empty() && text.iter().all(c => @ucd.general_category(c) is Nd),
      )
    ("islower" | "isupper", []) => BoolValue(case_test(text, name == "isupper"))
    ("find", [StrValue(s) | SafeStr(s)]) =>
      IntValue(
        match text.find(s) {
          Some(pos) => text.char_length(end=pos)
          None => -1
        },
      )
    ("count", [StrValue(s) | SafeStr(s)]) => {
      if s.is_empty() {
        return IntValue(text.char_length() + 1)
      }
      let mut rest = text[:]
      let mut n = 0
      while rest.split_once(s) is Some((_, tail)) {
        n += 1
        rest = tail
      }
      IntValue(n)
    }
    ("replace", [old, new] | [old, new, IntValue(_)]) if old.as_string()
      is Some(_) &&
      new.as_string() is Some(_) =>
      builtin_replace(
        state,
        base,
        [old, new, args.get(2).unwrap_or(Null)],
        base is SafeStr(_),
      )
    ("join", [seq]) => {
      let items = iterable_items(seq, state)
      state.consume(items.length())
      if !(base is SafeStr(_)) && items.any(v => v.as_string() is None) {
        raise RenderError("join expects strings")
      }
      join_values(
        items,
        base,
        base is SafeStr(_),
        state.options.max_output_size,
      )
    }
    _ => raise RenderError("Invalid arguments for " + name)
  }
}
