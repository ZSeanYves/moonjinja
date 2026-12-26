///|
/// Opaque outside the engine. A template can only access the members below.
enum TemplateObject {
  FunctionRef(String)
  Method(Value, String)
  Cycler(Array[Value], Ref[Int32])
  Joiner(Value, Ref[Bool])
  Pair(Value, Value, Bool) // groupby pairs also have named fields.
}

///|
fn TemplateObject::attribute(self : TemplateObject, name : String) -> Value {
  match (self, name) {
    (Cycler(items, pos), "current") => items[pos.val]
    (Cycler(_, pos), "pos") => IntValue(pos.val)
    (Cycler(items, _), "items") => ListValue(items)
    (Cycler(_, _), "next" | "reset") =>
      ObjectValue(Method(ObjectValue(self), name))
    (Joiner(sep, _), "sep") => sep
    (Joiner(_, used), "used") => BoolValue(used.val)
    (Pair(k, _, true), "grouper") => k
    (Pair(_, v, true), "list") => v
    _ => Undefined
  }
}

///|
fn get_attribute(
  state : EngineState,
  base : Value,
  name : String,
  items~ : Bool = false,
) -> Value raise JinjaError {
  match base {
    ObjectValue(obj) => obj.attribute(name)
    MapValue(m) if items && !(name is ("items" | "values" | "keys")) =>
      m.get(name).unwrap_or(Undefined)
    MapValue(m) if state.namespaces.any(ns => physical_equal(m, ns)) =>
      m.get(name).unwrap_or(Undefined)
    MapValue(_) if name is ("items" | "values" | "keys") =>
      ObjectValue(Method(base, name))
    Undefined => raise RenderError("Undefined value used in lookup")
    _ if items => lookup(base, StrValue(name))
    _ => Undefined
  }
}

///|
fn invoke_value(
  callee : Value,
  args : Array[Value],
  kwargs : Map[String, Value],
  state : EngineState,
) -> Value raise JinjaError {
  if callee is ObjectValue(FunctionRef(name)) {
    if state.macros.get(name) is Some(definition) {
      return invoke_macro(definition, args, kwargs, state)
    }
    ensure_extension_allowed(state, name, Function)
    guard state.environment.functions.get(name) is Some(f) else {
      raise RenderError("Unknown function: " + name)
    }
    return f(state, args, kwargs)
  }
  if !args.is_empty() || !kwargs.is_empty() {
    raise RenderError("Unexpected arguments for helper")
  }
  match callee {
    ObjectValue(Joiner(sep, used)) => {
      if used.val {
        return sep
      }
      used.val = true
      StrValue("")
    }
    ObjectValue(Method(ObjectValue(Cycler(items, pos)), name)) => {
      if name == "reset" {
        pos.val = 0
        return Null
      }
      let v = items[pos.val]
      pos.val = (pos.val + 1) % items.length()
      v
    }
    ObjectValue(Method(MapValue(m) as map, name)) => {
      state.consume(m.length())
      builtin_map_entries(map, name)
    }
    _ => raise RenderError("Value is not callable")
  }
}

///|
fn Environment::install_helpers(self : Environment) -> Unit {
  self.builtin("attr", [("name", Undefined)], (state, v, args) => {
    guard args[0].as_string() is Some(name) else {
      raise RenderError("Expected string argument for attr")
    }
    get_attribute(state, v, name)
  })
  self.functions["cycler"] = (_, args, kwargs) => {
    if args.is_empty() || !kwargs.is_empty() {
      raise RenderError("cycler requires one or more positional arguments")
    }
    ObjectValue(Cycler(args, Ref(0)))
  }
  self.functions["joiner"] = (_, args, kwargs) => {
    let options = bind_options(
      "joiner",
      [("sep", StrValue(", "))],
      args,
      kwargs,
    )
    ObjectValue(Joiner(options[0], Ref(false)))
  }
  self.functions["lipsum"] = (state, args, kwargs) => {
    let options = bind_options(
      "lipsum",
      [
        ("n", IntValue(5)),
        ("html", BoolValue(true)),
        ("min", IntValue(20)),
        ("max", IntValue(100)),
      ],
      args,
      kwargs,
    )
    guard options is [IntValue(n), html, IntValue(low), IntValue(high)] &&
      low >= 0 &&
      low < high else {
      raise RenderError("Invalid lipsum arguments")
    }
    lipsum(state, n.max(0), is_truthy(html), low, high)
  }
}

///|
fn lipsum(
  state : EngineState,
  n : Int32,
  html : Bool,
  low : Int32,
  high : Int32,
) -> Value raise JinjaError {
  let words = [
    "lorem", "ipsum", "dolor", "sit", "amet", "consectetur", "adipiscing", "elit",
    "sed", "tempor", "incididunt", "labore", "et", "dolore", "magna", "aliqua", "enim",
    "ad", "minim", "veniam", "quis", "nostrud", "ullamco", "laboris", "nisi", "ut",
    "aliquip", "ex", "ea", "commodo", "consequat",
  ]
  let buf = TextBuffer::new(state.options.max_output_size)
  state.consume(n)
  for i in 0..<n {
    if i > 0 {
      buf.add(if html { "\n" } else { "\n\n" })
    }
    if html {
      buf.add("<p>")
    }
    let count = low + @random.int32(limit=high - low)
    state.consume(count)
    let mut last = -1
    let mut start = 0
    let mut comma = 0
    for j in 0..<count {
      if j > 0 {
        buf.put(' ')
      }
      let choice = @random.int32(
        limit=words.length() - (if last < 0 { 0 } else { 1 }),
      )
      last = if last >= 0 && choice >= last { choice + 1 } else { choice }
      let word = words[last]
      buf.add(
        if j == start {
          word[:1].to_owned().to_upper() + word[1:].to_owned()
        } else {
          word
        },
      )
      if j + 1 < count {
        if j - start >= 10 + @random.int32(limit=10) {
          buf.put('.')
          start = j + 1
          comma = start
        } else if j - comma >= 3 + @random.int32(limit=5) {
          buf.put(',')
          comma = j + 1
        }
      }
    }
    buf.put('.')
    if html {
      buf.add("</p>")
    }
  }
  let result = buf.out.to_string()
  if html {
    SafeStr(result)
  } else {
    StrValue(result)
  }
}
