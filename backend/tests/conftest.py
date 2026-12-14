import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
os.environ.setdefault("RUN_IN_PROCESS_SCHEDULER", "false")
os.environ.setdefault("API_KEY", "test-key")
os.environ.setdefault("DEFAULT_RECIPIENTS", "prof.one@example.edu,prof.two@example.edu")
