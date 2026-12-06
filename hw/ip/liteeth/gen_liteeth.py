#!/usr/bin/env python3
#
# Deterministic front end of the LiteEth standalone generator
# (liteeth/gen.py, 'liteeth_gen').
#
# LiteX stamps the current time into the banners of the generated files
# (Verilog header/trailer, csr.csv, ...) with time.time(); only part of
# them honour SOURCE_DATE_EPOCH. To make 'make gen' repeatable
# (byte-identical outputs for the same inputs), time.time() is replaced
# by the constant SOURCE_DATE_EPOCH (set by the Makefile to the commit
# time of the pinned LiteEth SHA) before LiteX is imported. Run with
# TZ=UTC and PYTHONHASHSEED=0 (Makefile).
#
# Usage: gen_liteeth.py <config.yml> [liteeth_gen options]
#

import os
import sys
import time

epoch = os.environ.get("SOURCE_DATE_EPOCH")
if epoch is None:
    sys.exit("gen_liteeth.py: SOURCE_DATE_EPOCH is not set")
epoch = float(int(epoch))
time.time = lambda: epoch

from liteeth.gen import main  # noqa: E402

if __name__ == "__main__":
    main()
