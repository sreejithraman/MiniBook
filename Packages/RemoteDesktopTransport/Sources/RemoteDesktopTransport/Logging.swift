// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import os

/// The route a connection took, and failures the transports recovered from without reporting them.
let transportLog = Logger(subsystem: "world.sree.minibook", category: "transport")
