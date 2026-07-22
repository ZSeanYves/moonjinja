use std::io::{self, Read};

use minijinja::{AutoEscape, Environment};
use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
struct Case {
    name: String,
    template: String,
    context: serde_json::Value,
    autoescape: bool,
}

#[derive(Serialize)]
struct Outcome {
    name: String,
    output: String,
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut input = String::new();
    io::stdin().read_to_string(&mut input)?;
    let cases: Vec<Case> = serde_json::from_str(&input)?;
    let mut outcomes = Vec::with_capacity(cases.len());

    for case in cases {
        let mut environment = Environment::new();
        let autoescape = case.autoescape;
        environment.set_auto_escape_callback(move |_| {
            if autoescape {
                AutoEscape::Html
            } else {
                AutoEscape::None
            }
        });
        environment.add_template_owned(case.name.clone(), case.template)?;
        let output = environment
            .get_template(&case.name)?
            .render(case.context)?;
        outcomes.push(Outcome {
            name: case.name,
            output,
        });
    }

    serde_json::to_writer_pretty(io::stdout(), &outcomes)?;
    println!();
    Ok(())
}
