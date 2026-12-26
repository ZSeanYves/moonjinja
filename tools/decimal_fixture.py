"""Host bindings for the Decimal templates checked by jinja2-cli."""

import decimal
from jinja2.ext import Extension


class Decimals(Extension):
    def __init__(self, environment):
        super().__init__(environment)
        environment.globals.update(
            Decimal=decimal.Decimal,
            Context=decimal.Context,
            getcontext=decimal.getcontext,
            **{signal.__name__: signal for signal in decimal.getcontext().flags},
            **{name: getattr(decimal, name) for name in dir(decimal) if name.startswith("ROUND_")},
        )


class Compact(Decimals):
    def __init__(self, environment):
        super().__init__(environment)
        decimal.setcontext(decimal.Context(prec=4, rounding=decimal.ROUND_HALF_UP, Emin=-5, Emax=5))


class Untrapped(Decimals):
    def __init__(self, environment):
        super().__init__(environment)
        decimal.setcontext(decimal.Context(prec=4, Emin=-5, Emax=5, traps=[]))
