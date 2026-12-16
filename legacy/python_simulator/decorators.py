# This file contains decorators for the simulator.

# Just a simple invariant decorator that can be used to annotate invariants in the code.
def invariant(description: str):
    def decorator(func):
        func.__invariant_description__ = description
        return func

    return decorator


def pure(func):
    func.__pure__ = True
    return func
