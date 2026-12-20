-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- ZenOS PageBrowserWidget customisations, compiled only when the page browser first opens.
-- Shared helpers come from modules/reader/page_browser via ctx; each part adds its own, in this order.
return function(ctx)
    ctx.PageBrowserWidget = require("ui/widget/pagebrowserwidget")
    require("modules/reader/page_browser/widget/helpers")(ctx)
    require("modules/reader/page_browser/widget/focus")(ctx)
    require("modules/reader/page_browser/widget/pages")(ctx)
    require("modules/reader/page_browser/widget/header")(ctx)
    require("modules/reader/page_browser/widget/mirror")(ctx)
    require("modules/reader/page_browser/widget/lifecycle")(ctx)
    require("modules/reader/page_browser/widget/browser_panel")(ctx)
    require("modules/reader/page_browser/widget/layout")(ctx)
    require("modules/reader/page_browser/widget/render")(ctx)
    require("modules/reader/page_browser/widget/gestures")(ctx)
    require("modules/reader/page_browser/widget/keys")(ctx)
end
