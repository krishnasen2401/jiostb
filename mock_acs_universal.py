"""Compatibility wrapper delegating to mock_acs.py (single shared implementation)."""
from mock_acs import *  # noqa: F401, F403
from mock_acs import main

if __name__ == "__main__":
    main()
