"""Isolated Captive Lab launcher keeping all logs/PIDs in test logs/."""
import argparse
import os
import sys
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parent
REPO_ROOT = TEST_DIR.parent.parent
LOGS_DIR = TEST_DIR / "logs"
LOGS_DIR.mkdir(parents=True, exist_ok=True)

if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))


def main():
    parser = argparse.ArgumentParser(description="Isolated Captive Lab runner")
    parser.add_argument("--mode", choices=["wifi", "ethernet"], required=True)
    args = parser.parse_args()

    if args.mode == "wifi":
        import captive_wifi_lab as mod
        mod.BASE = LOGS_DIR
        mod.PID_FILE = LOGS_DIR / "captive-wifi-lab.pid"
    else:
        import captive_lab as mod
        mod.BASE = LOGS_DIR
        mod.PID_FILE = LOGS_DIR / "captive-lab.pid"

    mod.main()


if __name__ == "__main__":
    main()
