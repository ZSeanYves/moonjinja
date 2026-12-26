///|
/// Opaque outside the engine. A template can only access the members below.
enum TemplateObject {
  Record(HostRecord)
  Wide(@bigint.BigInt)
  Decimal(@decimal.Decimal)
  DecimalContext(DecimalRuntime)
  SilentUndefined // An inline conditional without an else clause.
  FunctionRef(String)
  Method(Value, String)
  Cycler(Array[Value], Ref[Int32])
  Joiner(Value, Ref[Bool])
  Tuple(Array[Value], TupleKind)
  Module(Map[String, Value])
  Macro(MacroHandle)
  Loop(LoopInfo, Int32)
}

///|
priv enum TupleKind {
  Plain
  Group
  DecimalTuple
}

///|
priv struct HostRecord {
  fields : Map[String, Value]
  methods : Map[String, String]
  items : Value?
  display : String
}

///|
/// Expose explicit attributes and bound methods. Each method maps to an
/// environment function receiving this record as its first argument.
/// Optional list or map items take precedence in bracket lookups only.
pub fn Value::record(
  fields : Map[String, Value],
  methods~ : Map[String, String] = {},
  items? : Value,
  display~ : String = "<record>",
) -> Value raise JinjaError {
  if items is Some(v) && !(v is (ListValue(_) | MapValue(_))) {
    raise RenderError("Record items must be a list or map")
  }
  ObjectValue(Record({ fields, methods, items, display, }))
}

///|
/// Read an explicit field of a record passed to an extension.
pub fn Value::field(self : Value, name : String) -> Value? {
  if self is ObjectValue(Record(record)) {
    record.fields.get(name)
  } else {
    None
  }
}

///|
fn TemplateObject::attribute(self : TemplateObject, name : String) -> Value {
  match (self, name) {
    (Record(r), key) =>
      match r.fields.get(key) {
        Some(v) => v
        None =>
          match r.methods.get(key) {
            Some(f) => ObjectValue(Method(ObjectValue(self), f))
            None => Undefined
          }
      }
    (DecimalContext(c), key) => c.attribute(key)
    (Decimal(_), "real") => ObjectValue(self)
    (Decimal(_), "imag") => ObjectValue(Decimal(@decimal.Decimal::zero()))
    (Decimal(_), key) if decimal_methods.contains(key) =>
      ObjectValue(Method(ObjectValue(self), name))
    (Cycler(items, pos), "current") => items[pos.val]
    (Cycler(_, pos), "pos") => IntValue(pos.val)
    (Cycler(items, _), "items") => ListValue(items)
    (Cycler(_, _), "next" | "reset") =>
      ObjectValue(Method(ObjectValue(self), name))
    (Joiner(sep, _), "sep") => sep
    (Joiner(_, used), "used") => BoolValue(used.val)
    (Tuple([k, _], Group), "grouper") => k
    (Tuple([_, v], Group), "list") => v
    (Tuple([v, _, _], DecimalTuple), "sign") => v
    (Tuple([_, v, _], DecimalTuple), "digits") => v
    (Tuple([_, _, v], DecimalTuple), "exponent") => v
    (Module(exports), key) => exports.get(key).unwrap_or(Undefined)
    (Loop(info, index), key) => info.field(index, key)
    (Macro(h), "name") => StrValue(h.name)
    (Macro(h), "arguments") =>
      ObjectValue(
        Tuple(h.signature.params.map(p => Value::StrValue(p.name)), Plain),
      )
    (Macro(h), "catch_kwargs") => BoolValue(h.signature.usage.kwargs)
    (Macro(h), "catch_varargs") => BoolValue(h.signature.usage.varargs)
    (Macro(h), "caller") => BoolValue(h.signature.usage.caller)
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
    ObjectValue(FunctionRef("Decimal")) if name
      is ("from_float" | "from_number") &&
      state.environment.functions.contains("Decimal." + name) =>
      ObjectValue(FunctionRef("Decimal." + name))
    ListValue(_) | ObjectValue(Tuple(_, _)) if name is ("count" | "index") =>
      ObjectValue(Method(base, name))
    StrValue(_) | SafeStr(_) if name
      is ("strip"
      | "lstrip"
      | "rstrip"
      | "lower"
      | "upper"
      | "startswith"
      | "endswith"
      | "split"
      | "replace"
      | "join"
      | "isspace"
      | "isdigit"
      | "isalpha"
      | "islower"
      | "isupper"
      | "find"
      | "count") => ObjectValue(Method(base, name))
    ObjectValue(Record(r) as obj) if items => {
      let v = obj.attribute(name)
      if v is Undefined && r.items is Some(data) {
        lookup(data, StrValue(name))
      } else {
        v
      }
    }
    ObjectValue(obj) => obj.attribute(name)
    ListValue(values) if name == "append" && !state.options.sandboxed => {
      state.consume(state.local_lists.length())
      if state.local_lists.any(list => physical_equal(list, values)) {
        ObjectValue(Method(base, name))
      } else {
        Undefined
      }
    }
    MapValue(m) if items && !(name is ("items" | "values" | "keys" | "get")) =>
      m.get(name).unwrap_or(Undefined)
    MapValue(m) if state.namespaces.any(ns => physical_equal(m, ns)) =>
      m.get(name).unwrap_or(Undefined)
    MapValue(_) if name is ("items" | "values" | "keys" | "get") =>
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
  match callee {
    ObjectValue(Method(ObjectValue(Record(_)) as receiver, name)) =>
      return invoke_value(
        ObjectValue(FunctionRef(name)),
        [receiver] + args,
        kwargs,
        state,
      )
    ObjectValue(Method(ListValue(items), "append")) => {
      // A callback can return a method captured by an earlier render.
      if state.options.sandboxed {
        raise RenderError("append is not allowed in sandbox mode")
      }
      guard args is [v] && kwargs.is_empty() else {
        raise RenderError("append expects one positional argument")
      }
      // Snapshot the element so that appending the list to itself cannot create a cycle.
      state.consume(1)
      items.push(deep_clone_value(state, v))
      return Null
    }
    ObjectValue(Method(ObjectValue(Decimal(n)), name)) =>
      return decimal_method(state.decimal, n, name, args, kwargs)
    ObjectValue(Method(ObjectValue(DecimalContext(c)), name)) =>
      return c.invoke(name, args, kwargs, state.options.sandboxed)
    ObjectValue(Macro(handle)) =>
      return invoke_macro(handle, args, kwargs, state)
    ObjectValue(Loop(info, i)) =>
      return info.invoke(i, "recurse", args, kwargs, state)
    ObjectValue(Method(ObjectValue(Loop(info, i)), op)) =>
      return info.invoke(i, op, args, kwargs, state)
    ObjectValue(Method(StrValue(text) | SafeStr(text) as base, name)) =>
      return string_method(state, base, text, name, args, kwargs)
    ObjectValue(Method(ListValue(items) | ObjectValue(Tuple(items, _)), name)) => {
      guard args is [needle] && kwargs.is_empty() else {
        raise RenderError(name + " expects one positional argument")
      }
      let mut total = 0
      for i, item in items {
        state.consume(1)
        if values_equal(state, item, needle) {
          if name == "index" {
            return IntValue(i)
          }
          total += 1
        }
      }
      if name == "index" {
        raise RenderError("Value not found in sequence")
      }
      return IntValue(total)
    }
    ObjectValue(Method(MapValue(m), "get")) => {
      guard kwargs.is_empty() && args.length() >= 1 && args.length() <= 2 else {
        raise RenderError("get expects one or two positional arguments")
      }
      let fallback = args.get(1).unwrap_or(Null)
      return if args[0].as_string() is Some(k) {
        m.get(k).unwrap_or(fallback)
      } else {
        fallback
      }
    }
    _ => ()
  }
  if callee is ObjectValue(FunctionRef(name)) {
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
