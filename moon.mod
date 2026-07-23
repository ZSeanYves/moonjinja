name = "ZSeanYves/moonjinja"

version = "0.2.1"

readme = "README.md"

repository = "https://github.com/ZSeanYves/moonjinja.git"

license = "Apache-2.0"

keywords = [ "template", "jinja", "html", "rendering" ]

description = "A Jinja-style runtime template engine for MoonBit"

source = "src"

options(
  exclude: [
    "codecov.yml",
    "tools",
    "tests",
    "src/*_test.mbt",
    "src/*_bench.mbt",
    "docs/MAINTENANCE_PLAN.md",
    "docs/RELEASE_CHECKLIST.md",
  ],
)
