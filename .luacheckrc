unused_args = false
std = "luajit"
self = false

-- Today's maximums, so neither grows; lowered as the giant files and functions are split.
max_line_length = 266
max_cyclomatic_complexity = 105

globals = {
    "G_reader_settings",
    "G_defaults",
    "ZenSpec",
    "table.pack",
    "table.unpack",
}

read_globals = {
    "_ENV",
}

exclude_files = {
    "dist/**",
}

-- Allow intentional throwaway locals like _i/_j (we avoid bare _ to keep gettext _() safe).
ignore = {
    "211/_.*", -- Unused local variable
    "231/_.*", -- Local variable is set but never accessed
    "dummy",
}

files["spec/lua"] = { std = "+busted" }
-- The test driver's end-of-book command and reader tools dispatcher are above the rest of the code.
files["spec/python/zen_ui_test_driver.koplugin/zen_test_commands/end_book.lua"] = { max_cyclomatic_complexity = 111 }
files["spec/python/zen_ui_test_driver.koplugin/reader_tools.lua"] = { max_cyclomatic_complexity = 344 }
