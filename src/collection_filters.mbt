///|
fn Environment::install_collection_filters(self : Environment) -> Unit {
  self.builtin("random", [], (state, v, _) => {
    guard v
      is (ListValue(_) | StrValue(_) | SafeStr(_) | ObjectValue(Tuple(_, _))) else {
      raise RenderError("random expects a sequence argument")
    }
    let items = iterable_items(v, state)
    if items.is_empty() {
      Undefined
    } else {
      items[@random.int32(limit=items.length())]
    }
  })
  self.builtin("batch", [("linecount", Undefined), ("fill_with", Null)], (
    state,
    v,
    args,
  ) => {
    guard args is [IntValue(width), fill] && width > 0 else {
      raise RenderError("batch needs a positive linecount argument")
    }
    let items = iterable_items(v, state)
    state.consume(items.length())
    let rows : Array[Value] = []
    let mut offset = 0
    while offset < items.length() {
      let n = width.min(items.length() - offset)
      let row = items[offset:offset + n].to_owned()
      if !(fill is Null) && n < width {
        state.consume(width - n)
        for _ in n..<width {
          row.push(fill)
        }
      }
      rows.push(ListValue(row))
      offset += n
    }
    ListValue(rows)
  })
  self.builtin("slice", [("slices", Undefined), ("fill_with", Null)], (
    state,
    v,
    args,
  ) => {
    guard args is [IntValue(count), fill] && count > 0 else {
      raise RenderError("slice argument cannot be zero or negative")
    }
    let items = iterable_items(v, state)
    state.consume(count)
    state.consume(items.length())
    let extra = items.length() % count
    let size = items.length() / count
    let columns : Array[Value] = []
    let mut offset = 0
    for i in 0..<count {
      let n = size + (if i < extra { 1 } else { 0 })
      let column = items[offset:offset + n].to_owned()
      // Jinja pads every short column, including all columns on exact division.
      if i >= extra && !(fill is Null) {
        column.push(fill)
      }
      columns.push(ListValue(column))
      offset += n
    }
    ListValue(columns)
  })
  self.builtin(
    "dictsort",
    [
      ("case_sensitive", BoolValue(false)),
      ("by", StrValue("key")),
      ("reverse", BoolValue(false)),
    ],
    (state, v, args) => {
      guard v is MapValue(m) &&
        args[1].as_string() is Some("key" | "value" as by) else {
        raise RenderError(
          "dictsort expects a map and a by argument of key or value",
        )
      }
      state.consume(m.length())
      ordered_filter(state, "sort", builtin_map_entries(v, "items"), [
        args[2],
        args[0],
        IntValue(if by == "key" { 0 } else { 1 }),
      ])
    },
  )
  self.builtin(
    "groupby",
    [
      ("attribute", Undefined),
      ("default", Null),
      ("case_sensitive", BoolValue(false)),
    ],
    builtin_groupby,
  )
}

///|
fn builtin_groupby(
  state : EngineState,
  v : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  let items = iterable_items(v, state)
  state.consume(items.length())
  let groups : Map[SortKey, (Value, Array[Value])] = Map([])
  let keys : Array[SortKey] = []
  let fallback = if args[1] is Null { Value::Undefined } else { args[1] }
  let path = attribute_path(args[0])
  for item in items {
    let label = attribute_key(item, path, fallback~)
    let key = sort_key(
      state,
      items.length(),
      label,
      is_truthy(args[2]),
      "groupby",
    )
    if groups.get(key) is Some((_, members)) {
      members.push(item)
    } else {
      if keys.get(0) is Some(first) && (first is Text(_)) != (key is Text(_)) {
        raise RenderError("Cannot compare strings and numbers")
      }
      keys.push(key)
      groups[key] = (label, [item])
    }
  }
  keys.sort_by((a, b) => a.compare(b))
  ListValue(
    keys.map(key => {
      let (label, members) = groups[key]
      ObjectValue(Tuple([label, ListValue(members)], Group))
    }),
  )
}
