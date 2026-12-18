-- Process-wide ZenOS state that features share, in place of internal `__ZEN_*` globals
-- (ARCHITECTURE.md > State). A plain table: any field may be nil, including on a fresh load.
return {}
