from homelhub_agent.system import SYSTEM

if SYSTEM == "android":
    from .android import setup  # noqa: F401
else:
    from .pc import setup  # noqa: F401
