///|
fn render_example() -> String raise @moonjinja.JinjaError {
  @moonjinja.render(
    "Hello {{ name | upper }}!",
    { "name": "MoonBit" },
    options=@moonjinja.RenderOptions::default().with_autoescape(true),
  )
}

///|
fn main {
  println(render_example()) catch {
    error => println("Render failed: \{error}")
  }
}
