///|
struct RenderOptions {
  decimal : @decimal.Context
  decimal_traps : Array[DecimalSignal]
  autoescape : Bool
  trim_blocks : Bool
  lstrip_blocks : Bool
  strict_undefined : Bool
  keep_trailing_newline : Bool
  fuel : Int32
  max_recursion : Int32
  max_output_size : Int32
  max_template_size : Int32
  max_range_size : Int32
  max_parse_depth : Int32
  max_include_depth : Int32
  max_cache_size : Int32
  sandboxed : Bool
  enable_macros : Bool
  enable_multi_template : Bool
  enable_loop_controls : Bool
}

///|
/// Read-only metadata passed to context-aware extensions.
struct ExtensionContext {
  variables : Map[String, Value]
  template_name : String
  autoescape : Bool
  sandboxed : Bool
}

///|
/// Read an isolated copy of a requested root variable. Loop and with
/// bindings are not part of the template's exported context.
pub fn ExtensionContext::lookup(
  self : ExtensionContext,
  name : String,
) -> Value? {
  self.variables.get(name)
}

///|
pub fn ExtensionContext::template_name(self : ExtensionContext) -> String {
  self.template_name
}

///|
pub fn ExtensionContext::autoescape(self : ExtensionContext) -> Bool {
  self.autoescape
}

///|
pub fn ExtensionContext::sandboxed(self : ExtensionContext) -> Bool {
  self.sandboxed
}

///|
pub fn RenderOptions::default() -> RenderOptions {
  {
    decimal: python_decimal_context,
    decimal_traps: default_decimal_traps,
    autoescape: false,
    trim_blocks: false,
    lstrip_blocks: false,
    strict_undefined: true,
    keep_trailing_newline: true,
    fuel: 100000,
    max_recursion: 128,
    max_output_size: 16 * 1024 * 1024,
    max_template_size: 4 * 1024 * 1024,
    max_range_size: 100000,
    max_parse_depth: 256,
    max_include_depth: 64,
    max_cache_size: 400,
    sandboxed: false,
    enable_macros: true,
    enable_multi_template: true,
    enable_loop_controls: true,
  }
}

///|
/// Match Jinja's default undefined and final-newline handling. Other limits
/// and sandbox settings are the same as in RenderOptions::default().
pub fn RenderOptions::jinja() -> RenderOptions {
  {
    ..RenderOptions::default(),
    strict_undefined: false,
    keep_trailing_newline: false,
  }
}

///|
/// When disabled, strip one final newline from template sources.
pub fn RenderOptions::with_keep_trailing_newline(
  self : RenderOptions,
  keep : Bool,
) -> RenderOptions {
  { ..self, keep_trailing_newline: keep, }
}

///|
pub fn RenderOptions::with_autoescape(
  self : RenderOptions,
  enabled : Bool,
) -> RenderOptions {
  { ..self, autoescape: enabled, }
}

///|
pub fn RenderOptions::with_whitespace_control(
  self : RenderOptions,
  trim_blocks : Bool,
  lstrip_blocks : Bool,
) -> RenderOptions {
  { ..self, trim_blocks, lstrip_blocks, }
}

///|
pub fn RenderOptions::with_strict_undefined(
  self : RenderOptions,
  enabled : Bool,
) -> RenderOptions {
  { ..self, strict_undefined: enabled, }
}

///|
pub fn RenderOptions::with_limits(
  self : RenderOptions,
  fuel : Int32,
  max_recursion : Int32,
  max_output_size : Int32,
) -> RenderOptions {
  { ..self, fuel, max_recursion, max_output_size, }
}

///|
pub fn RenderOptions::with_compile_limits(
  self : RenderOptions,
  max_template_size : Int32,
  max_range_size : Int32,
) -> RenderOptions {
  { ..self, max_template_size, max_range_size, }
}

///|
pub fn RenderOptions::with_structural_limits(
  self : RenderOptions,
  max_parse_depth : Int32,
  max_include_depth : Int32,
) -> RenderOptions {
  { ..self, max_parse_depth, max_include_depth, }
}

///|
/// Set the parsed-template cache capacity. Zero disables the cache.
pub fn RenderOptions::with_cache_capacity(
  self : RenderOptions,
  max_cache_size : Int32,
) -> RenderOptions {
  { ..self, max_cache_size, }
}

///|
/// Enable the restricted execution policy and force HTML autoescape.
pub fn RenderOptions::with_sandbox(
  self : RenderOptions,
  enabled : Bool,
) -> RenderOptions {
  { ..self, sandboxed: enabled, }
}

///|
/// Enable or disable optional language feature groups at compile time.
pub fn RenderOptions::with_features(
  self : RenderOptions,
  macros : Bool,
  multi_template : Bool,
  loop_controls : Bool,
) -> RenderOptions {
  {
    ..self,
    enable_macros: macros,
    enable_multi_template: multi_template,
    enable_loop_controls: loop_controls,
  }
}

///|
#derive(Eq, Hash)
priv enum ExtensionKind {
  Filter
  Function
  Test
}

///|
struct Environment {
  filters : Map[
    String,
    (EngineState, Value, Array[Value], Map[String, Value]) -> Value raise JinjaError,
  ]
  filter_tags : Map[String, String]
  globals : Map[String, Value]
  sources : Map[String, String]
  compiled : Map[String, Template]
  cache_order : Array[String]
  loader_sources : Map[String, Bool]
  loader_versions : Map[String, String]
  functions : Map[
    String,
    (EngineState, Array[Value], Map[String, Value]) -> Value raise JinjaError,
  ]
  tests : Map[
    String,
    (EngineState, Value, Array[Value], Map[String, Value]) -> Bool raise JinjaError,
  ]
  // Only host extensions have an entry. Approval must not remove copy isolation.
  sandbox_permissions : Map[(ExtensionKind, String), Bool]
  loader : Ref[((String) -> Result[String?, String])?]
  versioned_loader : Ref[((String) -> Result[(String, String), String])?]
  autoescape_callback : Ref[((String) -> Bool)?]
  options : Ref[RenderOptions]
}

///|
struct CompiledTemplate {
  environment : Environment
  name : String?
  template : Template
}

///|
// Built-ins capture only their fixed parameters. Copy the tables so each
// environment can independently replace or remove entries.
let builtin_registry : Environment = {
  let env = empty_environment(RenderOptions::default())
  env.install_builtins()
  env
}

///|
fn empty_environment(options : RenderOptions) -> Environment {
  {
    filter_tags: Map([]),
    globals: Map([]),
    sources: Map([]),
    compiled: Map([]),
    cache_order: [],
    loader_sources: Map([]),
    loader_versions: Map([]),
    filters: Map([]),
    functions: Map([]),
    tests: Map([]),
    sandbox_permissions: Map([]),
    loader: { val: None, },
    versioned_loader: { val: None, },
    autoescape_callback: { val: None, },
    options: Ref(options),
  }
}

///|
/// Create an isolated registry. Use options=RenderOptions::jinja() to opt
/// into Jinja's more permissive handling of missing values.
pub fn Environment::new(
  options~ : RenderOptions = RenderOptions::default(),
) -> Environment {
  {
    ..empty_environment(options),
    filters: builtin_registry.filters.copy(),
    functions: builtin_registry.functions.copy(),
    tests: builtin_registry.tests.copy(),
  }
}

///|
/// Register a snapshot of a value visible to templates and imported modules.
/// Local variables and render data take precedence.
pub fn[T : ToJson] Environment::add_global(
  self : Environment,
  name : String,
  value : T,
) -> Unit raise JinjaError {
  self.globals[name] = value_from_json(
    value.to_json(),
    self.options.val.max_recursion,
  )
}

///|
pub fn Environment::remove_global(self : Environment, name : String) -> Unit {
  self.globals.remove(name)
}

///|
pub fn Environment::set_options(
  self : Environment,
  options : RenderOptions,
) -> Unit {
  self.options.val = options
  self.clear_cache()
}

///|
fn Environment::options_for(
  self : Environment,
  template_name : String,
) -> RenderOptions {
  let options = self.options.val
  if options.sandboxed {
    return { ..options, autoescape: true, }
  }
  match self.autoescape_callback.val {
    Some(select) => { ..options, autoescape: select(template_name), }
    None => options
  }
}

///|
/// Select autoescape per logical template name (for example by suffix).
pub fn Environment::set_autoescape_callback(
  self : Environment,
  select : (String) -> Bool,
) -> Unit {
  self.autoescape_callback.val = Some(select)
}

///|
pub fn Environment::clear_autoescape_callback(self : Environment) -> Unit {
  self.autoescape_callback.val = None
}

///|
pub fn Environment::set_loader(
  self : Environment,
  loader : (String) -> Result[String, String],
) -> Unit {
  self.set_optional_loader(name => {
    match loader(name) {
      Ok(s) => Ok(Some(s))
      Err(message) => Err(message)
    }
  })
}

///|
/// Return Ok(None) for an absent template. Only absence allows the next
/// candidate or an 'ignore missing' include. Errors always propagate.
pub fn Environment::set_optional_loader(
  self : Environment,
  loader : (String) -> Result[String?, String],
) -> Unit {
  self.clear_loader_cache()
  self.loader.val = Some(loader)
  self.versioned_loader.val = None
}

///|
/// Install a loader that returns `(source, version)` and automatically
/// recompiles an entry when its version changes.
pub fn Environment::set_versioned_loader(
  self : Environment,
  loader : (String) -> Result[(String, String), String],
) -> Unit {
  self.clear_loader_cache()
  self.loader.val = None
  self.versioned_loader.val = Some(loader)
}

///|
fn Environment::clear_loader_cache(self : Environment) -> Unit {
  for name in self.loader_sources.keys().to_array() {
    self.reload_template(name)
  }
}

///|
/// Drop compiled templates and loader results, preserving registered sources.
pub fn Environment::clear_cache(self : Environment) -> Unit {
  self.compiled.clear()
  self.cache_order.clear()
  self.clear_loader_cache()
}

///|
/// Invalidate one parsed template and any loader-owned source snapshot.
pub fn Environment::reload_template(self : Environment, name : String) -> Unit {
  self.compiled.remove(name)
  self.remove_cache_order(name)
  if self.loader_sources.contains(name) {
    self.sources.remove(name)
    self.loader_sources.remove(name)
    self.loader_versions.remove(name)
  }
}

///|
pub fn Environment::remove_template(self : Environment, name : String) -> Unit {
  self.sources.remove(name)
  self.compiled.remove(name)
  self.remove_cache_order(name)
  self.loader_sources.remove(name)
  self.loader_versions.remove(name)
}

///|
pub fn Environment::add_filter(
  self : Environment,
  name : String,
  filter : (Value, Array[Value]) -> Result[Value, String],
) -> Unit {
  self.add_context_filter(name, (_, v, args, kwargs) => {
    if !kwargs.is_empty() {
      return Err("Filter does not accept keyword arguments: " + name)
    }
    filter(v, args)
  })
}

///|
pub fn Environment::remove_filter(self : Environment, name : String) -> Unit {
  self.filters.remove(name)
  self.sandbox_permissions.remove((Filter, name))
}

///|
/// Render a single-expression tag through a filter, with its usual
/// autoescape, argument isolation, and sandbox permissions.
pub fn Environment::add_filter_tag(
  self : Environment,
  name : String,
  filter : String,
) -> Unit {
  self.filter_tags[name] = filter
  self.clear_cache()
}

///|
pub fn Environment::add_context_filter(
  self : Environment,
  name : String,
  filter : (ExtensionContext, Value, Array[Value], Map[String, Value]) -> Result[
    Value,
    String,
  ],
  capture~ : Array[String] = [],
) -> Unit {
  self.filters[name] = (state, v, args, kwargs) => {
    let result = filter(
      extension_context(state, capture),
      deep_clone_value(state, v),
      args.map(arg => deep_clone_value(state, arg)),
      deep_clone_map(state, kwargs),
    )
    match result {
      Ok(output) => deep_clone_value(state, output)
      Err(message) => raise RenderError(message)
    }
  }
  self.sandbox_permissions[(Filter, name)] = false
}

///|
pub fn Environment::add_function(
  self : Environment,
  name : String,
  function : (Array[Value]) -> Result[Value, String],
) -> Unit {
  self.add_context_function(name, (_, args, kwargs) => {
    if !kwargs.is_empty() {
      return Err("Function does not accept keyword arguments: " + name)
    }
    function(args)
  })
}

///|
pub fn Environment::remove_function(self : Environment, name : String) -> Unit {
  self.functions.remove(name)
  self.sandbox_permissions.remove((Function, name))
}

///|
pub fn Environment::add_context_function(
  self : Environment,
  name : String,
  function : (ExtensionContext, Array[Value], Map[String, Value]) -> Result[
    Value,
    String,
  ],
  capture~ : Array[String] = [],
) -> Unit {
  self.functions[name] = (state, args, kwargs) => {
    let result = function(
      extension_context(state, capture),
      args.map(arg => deep_clone_value(state, arg)),
      deep_clone_map(state, kwargs),
    )
    match result {
      Ok(output) => deep_clone_value(state, output)
      Err(message) => raise RenderError(message)
    }
  }
  self.sandbox_permissions[(Function, name)] = false
}

///|
pub fn Environment::add_test(
  self : Environment,
  name : String,
  test_function : (Value, Array[Value]) -> Result[Bool, String],
) -> Unit {
  self.add_context_test(name, (_, v, args, kwargs) => {
    if !kwargs.is_empty() {
      return Err("Test does not accept keyword arguments: " + name)
    }
    test_function(v, args)
  })
}

///|
pub fn Environment::remove_test(self : Environment, name : String) -> Unit {
  self.tests.remove(name)
  self.sandbox_permissions.remove((Test, name))
}

///|
pub fn Environment::add_context_test(
  self : Environment,
  name : String,
  test_function : (ExtensionContext, Value, Array[Value], Map[String, Value]) -> Result[
    Bool,
    String,
  ],
  capture~ : Array[String] = [],
) -> Unit {
  self.tests[name] = (state, v, args, kwargs) => {
    let result = test_function(
      extension_context(state, capture),
      deep_clone_value(state, v),
      args.map(arg => deep_clone_value(state, arg)),
      deep_clone_map(state, kwargs),
    )
    match result {
      Ok(pass) => pass
      Err(message) => raise RenderError(message)
    }
  }
  self.sandbox_permissions[(Test, name)] = false
}

///|
/// Allow a single registered filter, without approving tests or functions with the same name.
pub fn Environment::allow_filter_in_sandbox(
  self : Environment,
  name : String,
) -> Unit {
  self.approve(Filter, name)
}

///|
pub fn Environment::allow_function_in_sandbox(
  self : Environment,
  name : String,
) -> Unit {
  self.approve(Function, name)
}

///|
pub fn Environment::allow_test_in_sandbox(
  self : Environment,
  name : String,
) -> Unit {
  self.approve(Test, name)
}

///|
fn Environment::approve(
  self : Environment,
  kind : ExtensionKind,
  name : String,
) -> Unit {
  if self.sandbox_permissions.contains((kind, name)) {
    self.sandbox_permissions[(kind, name)] = true
  }
}

///|
/// Allow all currently registered extensions with this name.
pub fn Environment::allow_extension_in_sandbox(
  self : Environment,
  name : String,
) -> Unit {
  for kind in [ExtensionKind::Filter, Test, Function] {
    self.approve(kind, name)
  }
}

///|
pub fn Environment::add_template(
  self : Environment,
  name : String,
  source : String,
) -> Unit raise JinjaError {
  validate_template_name(name)
  let template = self.compile_source(name, source)
  self.sources[name] = source
  self.cache_template(name, template)
  self.loader_sources.remove(name)
  self.loader_versions.remove(name)
}

///|
fn Environment::resolve_template(
  self : Environment,
  name : String,
) -> Template raise JinjaError {
  guard self.find_template(name) is Some(template) else {
    raise RenderError("Template not found: " + name)
  }
  template
}

///|
fn Environment::find_template(
  self : Environment,
  name : String,
) -> Template? raise JinjaError {
  validate_template_name(name)
  if self.loader_sources.contains(name) || !self.sources.contains(name) {
    match self.versioned_loader.val {
      Some(loader) => return Some(self.resolve_versioned_template(name, loader))
      None => ()
    }
  }
  match self.compiled.get(name) {
    Some(template) => {
      self.touch_cache(name)
      Some(template)
    }
    None => {
      let (source, from_loader) = match self.sources.get(name) {
        Some(source) => (source, false)
        None =>
          match self.loader.val {
            Some(loader) =>
              match loader(name) {
                Ok(Some(source)) => (source, true)
                Ok(None) => return None
                Err(message) => raise RenderError(message)
              }
            None => return None
          }
      }
      let template = self.compile_source(name, source)
      if !from_loader || self.options.val.max_cache_size > 0 {
        self.sources[name] = source
      }
      self.cache_template(name, template)
      if from_loader && self.options.val.max_cache_size > 0 {
        self.loader_sources[name] = true
      }
      Some(template)
    }
  }
}

///|
fn Environment::resolve_versioned_template(
  self : Environment,
  name : String,
  loader : (String) -> Result[(String, String), String],
) -> Template raise JinjaError {
  let (source, version) = match loader(name) {
    Ok(loaded) => loaded
    Err(message) => raise RenderError(message)
  }
  match (self.loader_versions.get(name), self.compiled.get(name)) {
    (Some(previous), Some(template)) if previous == version => {
      self.touch_cache(name)
      return template
    }
    _ => ()
  }
  let template = self.compile_source(name, source)
  if self.options.val.max_cache_size > 0 {
    self.sources[name] = source
    self.loader_sources[name] = true
    self.loader_versions[name] = version
  }
  self.cache_template(name, template)
  template
}

///|
fn Environment::compile_source(
  self : Environment,
  name : String,
  source : String,
) -> Template raise JinjaError {
  if utf8_length(source) > self.options.val.max_template_size {
    raise LexerError(
      "Template '" + name + "' exceeds the configured source size limit",
    )
  }
  parse(
    tokenize(source, self.options.val),
    filter_tags=self.filter_tags,
    max_depth=self.options.val.max_parse_depth,
    enable_macros=self.options.val.enable_macros,
    enable_multi_template=self.options.val.enable_multi_template,
    enable_loop_controls=self.options.val.enable_loop_controls,
  ) catch {
    LexerError(message) =>
      raise LexerError("Template '" + name + "': " + message)
    ParseError(message) =>
      raise ParseError("Template '" + name + "': " + message)
    RenderError(message) =>
      raise RenderError("Template '" + name + "': " + message)
  }
}

///|
fn Environment::remove_cache_order(self : Environment, name : String) -> Unit {
  for index, cached_name in self.cache_order {
    if cached_name == name {
      ignore(self.cache_order.remove(index))
      return
    }
  }
}

///|
fn Environment::touch_cache(self : Environment, name : String) -> Unit {
  if self.cache_order.last() == Some(name) {
    return
  }
  self.remove_cache_order(name)
  self.cache_order.push(name)
}

///|
fn Environment::cache_template(
  self : Environment,
  name : String,
  template : Template,
) -> Unit {
  let capacity = self.options.val.max_cache_size
  if capacity <= 0 {
    self.compiled.remove(name)
    self.remove_cache_order(name)
    return
  }
  self.compiled[name] = template
  self.touch_cache(name)
  while self.cache_order.length() > capacity {
    let evicted = self.cache_order.remove(0)
    self.compiled.remove(evicted)
    if self.loader_sources.contains(evicted) {
      self.sources.remove(evicted)
      self.loader_sources.remove(evicted)
      self.loader_versions.remove(evicted)
    }
  }
}

///|
/// Compile a string without adding it to the named template cache. The
/// returned template uses this environment's globals, loaders and filters.
pub fn Environment::from_string(
  self : Environment,
  source : String,
) -> CompiledTemplate raise JinjaError {
  let name = "<string>"
  {
    environment: self,
    name: None,
    template: self.compile_source(name, source),
  }
}

///|
/// Render an inline template once. For repeated renders, use from_string.
pub fn[T : ToJson] Environment::render_string(
  self : Environment,
  source : String,
  data : T,
) -> String raise JinjaError {
  self.from_string(source).render(data)
}

///|
/// Render a string with the built-in filters and the supplied data.
pub fn[T : ToJson] render(
  source : String,
  data : T,
  options~ : RenderOptions = RenderOptions::default(),
) -> String raise JinjaError {
  Environment::new(options~).render_string(source, data)
}

///|
/// Load the first available template, preserving the order of candidates.
pub fn Environment::select_template(
  self : Environment,
  names : Array[String],
) -> CompiledTemplate raise JinjaError {
  guard self.find_first(names) is Some(t) else {
    raise RenderError("Template not found: " + names.join(", "))
  }
  t
}

///|
fn Environment::find_first(
  self : Environment,
  names : Array[String],
) -> CompiledTemplate? raise JinjaError {
  for name in names {
    if self.find_template(name) is Some(template) {
      return Some({ environment: self, name: Some(name), template, })
    }
  }
  None
}

///|
pub fn Environment::get_template(
  self : Environment,
  name : String,
) -> CompiledTemplate raise JinjaError {
  let template = self.resolve_template(name)
  { environment: self, name: Some(name), template, }
}

///|
pub fn[T : ToJson] Environment::render(
  self : Environment,
  name : String,
  value : T,
) -> String raise JinjaError {
  self.get_template(name).render(value)
}

///|
pub fn[T : ToJson] CompiledTemplate::render(
  self : CompiledTemplate,
  value : T,
) -> String raise JinjaError {
  self.render_json(value.to_json())
}

///|
/// Typed values override same-name keys in the JSON context for this render.
pub fn CompiledTemplate::render_json(
  self : CompiledTemplate,
  value : Json,
  values~ : Map[String, Value] = {},
  decimal_flags? : Array[DecimalSignal],
) -> String raise JinjaError {
  let output = RenderOutput::Buffered(StringBuilder())
  self.render_into(value, values, output, decimal_flags)
  output.to_string()
}

///|
/// Render JSON data incrementally into a caller-provided sink.
pub fn CompiledTemplate::render_json_to(
  self : CompiledTemplate,
  value : Json,
  write : (String) -> Unit,
  values~ : Map[String, Value] = {},
  decimal_flags? : Array[DecimalSignal],
) -> Unit raise JinjaError {
  self.render_into(value, values, Streaming(write), decimal_flags)
}

///|
/// Convert a MoonBit value with `ToJson` and render it incrementally.
pub fn[T : ToJson] CompiledTemplate::render_to(
  self : CompiledTemplate,
  value : T,
  write : (String) -> Unit,
) -> Unit raise JinjaError {
  self.render_json_to(value.to_json(), write)
}

///|
fn context_from_json(
  value : Json,
  depth : Int32,
) -> Map[String, Value] raise JinjaError {
  match value {
    Object(entries) => {
      let context : Map[String, Value] = Map([])
      for key, item in entries {
        context[key] = value_from_json(item, depth)
      }
      context
    }
    _ => { "value": value_from_json(value, depth) }
  }
}

///|
fn value_from_json(value : Json, depth : Int32) -> Value raise JinjaError {
  if depth < 0 {
    raise RenderError("Context recursion limit exceeded")
  }
  match value {
    Null => Value::Null
    True => BoolValue(true)
    False => BoolValue(false)
    Number(number, repr~) => json_number(number, repr)
    String(text) => StrValue(text)
    Array(items) =>
      ListValue(items.map(item => value_from_json(item, depth - 1)))
    Object(entries) => {
      let result : Map[String, Value] = Map([])
      for key, item in entries {
        result[key] = value_from_json(item, depth - 1)
      }
      MapValue(result)
    }
  }
}

///|
fn validate_template_name(name : String) -> Unit raise JinjaError {
  if name == "" {
    raise RenderError("Template name cannot be empty")
  }
  let unified = name.replace_all(old="\\", new="/")
  if unified.has_prefix("/") {
    raise RenderError("Absolute template names are not allowed")
  }
  if unified.length() >= 2 &&
    unified[1].to_int() == ':'.to_int() &&
    (
      (
        'a'.to_int() <= unified[0].to_int() &&
        unified[0].to_int() <= 'z'.to_int()
      ) ||
      (
        'A'.to_int() <= unified[0].to_int() &&
        unified[0].to_int() <= 'Z'.to_int()
      )
    ) {
    raise RenderError("Drive-letter template names are not allowed")
  }
  for part in unified.split("/") {
    if part == ".." {
      raise RenderError("Parent template paths are not allowed")
    }
  }
}
