///|
/// Bind positional and named arguments once. Undefined marks a required slot.
fn bind_options(
  name : String,
  params : Array[(String, Value)],
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Array[Value] raise JinjaError {
  if args.length() > params.length() {
    raise RenderError("Too many arguments for " + name)
  }
  for key, _ in kwargs {
    if !params.any(p => p.0 == key) {
      raise RenderError("Unknown argument '" + key + "' for " + name)
    }
  }
  let result = []
  for i, p in params {
    let (key, fallback) = p
    if i < args.length() {
      if kwargs.contains(key) {
        raise RenderError("Duplicate argument '" + key + "' for " + name)
      }
      result.push(args[i])
    } else if kwargs.get(key) is Some(v) {
      result.push(v)
    } else if fallback is Undefined {
      raise RenderError("Missing argument '" + key + "' for " + name)
    } else {
      result.push(fallback)
    }
  }
  result
}

///|
fn Environment::builtin(
  self : Environment,
  name : String,
  params : Array[(String, Value)],
  f : (EngineState, Value, Array[Value]) -> Value raise JinjaError,
) -> Unit {
  self.filters[name] = (state, v, args, kwargs) => {
    f(state, v, bind_options(name, params, args, kwargs))
  }
}

///|
fn Environment::simple_filter(
  self : Environment,
  name : String,
  f : (Value, Array[Value]) -> Value raise JinjaError,
) -> Unit {
  self.builtin(name, [], (_, v, args) => f(v, args))
}

///|
fn Environment::install_filters(self : Environment) -> Unit {
  self.install_collection_filters()
  self.install_numeric_filters()
  self.install_text_filters()
  self.install_web_filters()
  self.simple_filter("upper", builtin_upper)
  self.simple_filter("lower", builtin_lower)
  self.simple_filter("capitalize", builtin_capitalize)
  self.simple_filter("title", builtin_title)
  self.simple_filter("wordcount", builtin_wordcount)
  self.simple_filter("first", builtin_first)
  self.simple_filter("last", builtin_last)
  self.simple_filter("reverse", builtin_reverse)
  self.simple_filter("abs", builtin_abs)
  self.simple_filter("length", builtin_length)
  self.simple_filter("count", builtin_length)
  self.builtin("trim", [("chars", Null)], (_, v, args) => builtin_trim(v, args))
  self.builtin("split", [("separator", StrValue(","))], builtin_split)
  self.builtin("safe", [], (state, v, _) => {
    SafeStr(render_text(v, false, state.options.max_output_size))
  })
  self.builtin("string", [], (state, v, _) => {
    if v is SafeStr(_) {
      v
    } else {
      StrValue(render_text(v, false, state.options.max_output_size))
    }
  })
  for name in ["e", "escape", "forceescape"] {
    self.builtin(name, [], (state, v, _) => {
      let subject = if name == "forceescape" && v is SafeStr(s) {
        Value::StrValue(s)
      } else {
        v
      }
      SafeStr(render_text(subject, true, state.options.max_output_size))
    })
  }
  for name in ["default", "d"] {
    self.builtin(
      name,
      [("default_value", StrValue("")), ("boolean", BoolValue(false))],
      (_, v, args) => builtin_default(v, args),
    )
  }
  for name in ["items", "keys", "values"] {
    self.builtin(name, [], (state, v, _) => {
      if v is Undefined && name == "items" {
        return ListValue([])
      }
      if v is MapValue(entries) {
        state.consume(entries.length())
      }
      builtin_map_entries(v, name)
    })
  }
  self.builtin(
    "replace",
    [("old", Undefined), ("new", Undefined), ("count", Null)],
    builtin_replace,
  )
  self.builtin("tojson", [("indent", Null)], (state, v, args) => {
    let indent = match args[0] {
      Null => None
      IntValue(n) => Some(n.max(0))
      _ => raise RenderError("Expected integer indent")
    }
    let buf = TextBuffer::new(state.options.max_output_size)
    buf.serialize(v, true, indent, 0)
    SafeStr(buf.out.to_string())
  })
  self.builtin("list", [], (state, v, _) => ListValue(iterable_items(v, state)))
  self.builtin("join", [("d", StrValue("")), ("attribute", Null)], (
    state,
    v,
    args,
  ) => {
    let items = iterable_items(v, state)
    state.consume(items.length())
    let values = items.map(item => {
      let key = attribute_key(item, args[1])
      reject_undefined(key, state, "join")
      key
    })
    join_values(
      values,
      args[0],
      state.options.autoescape,
      state.options.max_output_size,
    )
  })
  self.builtin("sum", [("attribute", Null), ("start", IntValue(0))], (
    state,
    v,
    args,
  ) => {
    let items = iterable_items(v, state)
    state.consume(items.length())
    let mut total = args[1]
    for item in items {
      total = apply_binop(state, total, Add, attribute_key(item, args[0]))
    }
    total
  })
  for name in ["min", "max", "unique", "sort"] {
    let params : Array[(String, Value)] = []
    if name == "sort" {
      params.push(("reverse", BoolValue(false)))
    }
    params.push(("case_sensitive", BoolValue(false)))
    params.push(("attribute", Null))
    self.builtin(name, params, (state, v, args) => {
      ordered_filter(state, name, v, args)
    })
  }
  self.filters["format"] = builtin_format
  self.filters["map"] = map_filter
  for name in ["select", "reject", "selectattr", "rejectattr"] {
    self.filters[name] = (state, v, args, kwargs) => {
      select_filter(state, name, v, args, kwargs)
    }
  }
}

///|
fn map_filter(
  state : EngineState,
  v : Value,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  let items = iterable_items(v, state)
  state.consume(items.length())
  if args is [StrValue(name), .. rest] {
    guard state.environment.filters.contains(name) else {
      raise RenderError("Unknown filter: " + name)
    }
    ensure_extension_allowed(state, name, Filter)
    let extra = rest.to_owned()
    return ListValue(
      items.map(item => run_filter(state, name, item, extra, kwargs)),
    )
  }
  guard args.is_empty() && kwargs.get("attribute") is Some(attr) else {
    raise RenderError("map expects a filter name or attribute argument")
  }
  for key, _ in kwargs {
    if key != "attribute" && key != "default" {
      raise RenderError("Unknown argument '" + key + "' for map")
    }
  }
  let fallback = kwargs.get("default").unwrap_or(Undefined)
  ListValue(items.map(item => attribute_key(item, attr, fallback~)))
}

///|
fn select_filter(
  state : EngineState,
  name : String,
  v : Value,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  let by_attr = name.has_suffix("attr")
  let invert = name.has_prefix("reject")
  let offset = if by_attr { 1 } else { 0 }
  if args.length() < offset {
    raise RenderError("Missing attribute for " + name)
  }
  let attr = if by_attr { args[0] } else { Value::Null }
  let predicate = match args.get(offset) {
    Some(StrValue(test_name)) => {
      guard state.environment.tests.contains(test_name) else {
        raise RenderError("Unknown test: " + test_name)
      }
      ensure_extension_allowed(state, test_name, Test)
      Some(test_name)
    }
    None if kwargs.is_empty() => None
    _ => raise RenderError("Expected test name for " + name)
  }
  let extra = if predicate is Some(_) {
    args[offset + 1:].to_owned()
  } else {
    []
  }
  let items = iterable_items(v, state)
  state.consume(items.length())
  ListValue(
    items.filter(item => {
      let subject = attribute_key(item, attr)
      let selected = match predicate {
        Some(test_name) => run_test(state, test_name, subject, extra, kwargs)
        None => {
          reject_undefined(subject, state, name)
          is_truthy(subject)
        }
      }
      selected != invert
    }),
  )
}

///|
#derive(Eq, Hash)
priv enum SortKey {
  Numeric(Double)
  Text(String)
  Empty
}

///|
fn SortKey::compare(self : SortKey, other : SortKey) -> Int32 {
  match (self, other) {
    (Text(a), Text(b)) => compare_text(a, b)
    (Numeric(a), Numeric(b)) => a.compare(b)
    _ => 0
  }
}

///|
fn sort_key(
  value : Value,
  sensitive : Bool,
  name : String,
) -> SortKey raise JinjaError {
  match value {
    StrValue(s) | SafeStr(s) =>
      Text(if sensitive { s } else { change_case(s, false) })
    IntValue(n) => Numeric(n.to_double())
    DoubleValue(n) => Numeric(n)
    BoolValue(b) => Numeric(if b { 1.0 } else { 0.0 })
    Null if name == "unique" => Empty
    _ => raise RenderError("Invalid key for " + name)
  }
}

///|
fn ordered_filter(
  state : EngineState,
  name : String,
  v : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  let items = iterable_items(v, state)
  state.consume(items.length())
  let (reverse, sensitive, attr) = match args {
    [BoolValue(reverse), BoolValue(sensitive), attr] =>
      (reverse, sensitive, attr)
    [BoolValue(sensitive), attr] => (false, sensitive, attr)
    _ => raise RenderError("Expected boolean reverse and case_sensitive flags")
  }
  let key = fn(item : Value) -> SortKey raise JinjaError {
    sort_key(attribute_key(item, attr), sensitive, name)
  }
  if name == "unique" {
    let seen : Map[SortKey, Bool] = Map([])
    return ListValue(
      items.filter(item => {
        let k = key(item)
        if seen.contains(k) {
          false
        } else {
          seen[k] = true
          true
        }
      }),
    )
  }
  if items.is_empty() {
    return if name == "sort" { ListValue([]) } else { Undefined }
  }
  let mut best = items[0]
  let mut best_key = key(best)
  let pairs : Array[(SortKey, Value)] = []
  for item in items {
    let k = key(item)
    if (k is Text(_)) != (best_key is Text(_)) {
      raise RenderError("Cannot compare strings and numbers")
    }
    if name == "sort" {
      pairs.push((k, item))
    } else if (name == "min" && k.compare(best_key) < 0) ||
      (name == "max" && k.compare(best_key) > 0) {
      best = item
      best_key = k
    }
  }
  if name != "sort" {
    return best
  }
  pairs
  .mut_view()
  .stable_sort_by((a, b) => {
    if reverse {
      b.0.compare(a.0)
    } else {
      a.0.compare(b.0)
    }
  })
  ListValue(pairs.map(pair => pair.1))
}
