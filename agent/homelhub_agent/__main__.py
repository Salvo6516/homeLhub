import sys
from pathlib import Path

# The libraries included in the package for servers.
lib = Path(__file__).resolve().parent.parent / "lib"
if lib.is_dir():
    sys.path.insert(1, str(lib))

from .cli import main       # noqa: E402

main()
