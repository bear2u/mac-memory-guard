#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source env.sh
swiftc Sources/Memory.swift Sources/Targets.swift Sources/Usage.swift Tests/Unit.swift -o .build/unit
.build/unit
swiftc Sources/Memory.swift Sources/Targets.swift Sources/Usage.swift Tests/Inventory.swift -o .build/inventory
.build/inventory
swiftc Sources/{Memory,Targets,Usage,Dashboard,Monitor}.swift Tests/Render.swift -o .build/render
.build/render
.build/render --usage
