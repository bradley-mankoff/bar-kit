# Host app memory measurement

- Date: 2026-12-13
- Mac model: MacBookPro18,2 (Apple M1 Max)
- macOS version: 27.2.1 (26B131)
- Host app: BarKitHostThree.app (three Bars, one process), BarKitHostOne.app (one Bar, the same binary with --only usage-bar), each measured with footprint of its launched pid after settling

| App | Popup | Footprint |
|---|---|---|
| UsageBar | running today | 40 MB |
| ArchonBar | running today | 43 MB |
| MemoryBar | running today | 20 MB |
| Host app, three Bars | closed | 25 MB |
| Host app, three Bars | usage-bar open | 32 MB |
| Host app, three Bars | archon-bar open | 34 MB |
| Host app, three Bars | memory-bar open | 33 MB |
| Host app, three Bars | all three opened once each | 39 MB |
| Host app, one Bar | closed | 20 MB |
| Host app, one Bar | usage-bar open | 28 MB |

Today's three Bars total: 103 MB
Host app, three Bars, menus closed: 25 MB
Difference, today's total minus the Host app closed: 78 MB
