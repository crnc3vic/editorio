"""The rows. Each one starts on a Mac where Editorio never ran, with fresh copies of the test files."""

import functools

ALL = []


class Row:
    def __init__(self, id, area, must, run):
        self.id, self.area, self.must, self.run = id, area, must, run


def row(area, must, id=None):
    """`must` says what a user has to find. The function name is the row's id."""
    def add(function):
        ALL.append(Row(id or function.__name__.strip("_").replace("_", "-"), area, must, function))
        return function
    return add


def each(cases, area, must):
    """One row per case: `cases` maps the ending of the id to the arguments. `must` may hold {} for the case."""
    def add(function):
        base = function.__name__.strip("_").replace("_", "-")
        for name, values in cases.items():
            values = values if isinstance(values, tuple) else (values,)
            ALL.append(Row(f"{base}-{name}", area, must.replace("{}", name), functools.partial(call, function, values)))
        return function
    return add


def call(function, values, app):
    return function(app, *values)


from . import opening, files, tabs, views, writing, scripts, scrolling, minimap, searching, markdown, sharing, saving, looks, system, performance  # noqa: E402,F401
