"""Isolated Mock ACS launcher for testing 2024+2009 RILROOTCA pinning bypass.

Keeps all logs cleanly inside experiments/unlock-25-1-9-test/logs/ without
writing any files into the main repository root.
"""
import os
import sys

TEST_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(TEST_DIR, "..", ".."))
LOGS_DIR = os.path.join(TEST_DIR, "logs")
CERT_PATH = os.path.join(TEST_DIR, "acs_chain_2024_and_2009.pem")

os.makedirs(LOGS_DIR, exist_ok=True)
if REPO_ROOT not in sys.path:
    sys.path.insert(0, REPO_ROOT)

# Inject --cert <CERT_PATH> and --lock-cert unless caller supplied --cert
if "--cert" not in sys.argv:
    sys.argv.extend(["--cert", CERT_PATH, "--lock-cert"])
if "--model" not in sys.argv:
    sys.argv.extend(["--model", "rilrootca"])

import mock_acs  # noqa: E402

# Redirect all output logs cleanly to test logs/ folder
mock_acs.LOG_FILE = os.path.join(LOGS_DIR, "mock_acs.log")
mock_acs.PACKET_LOG_FILE = os.path.join(LOGS_DIR, "mock_acs_packets.log")


def main():
    pid_path = os.path.join(LOGS_DIR, "test_acs.pid")
    try:
        with open(pid_path, "w", encoding="ascii") as pf:
            pf.write(str(os.getpid()))
    except Exception:
        pass
    try:
        mock_acs.main()
    finally:
        try:
            if os.path.exists(pid_path):
                os.remove(pid_path)
        except Exception:
            pass


if __name__ == "__main__":
    main()
