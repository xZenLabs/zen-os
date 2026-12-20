-- SPDX-License-Identifier: AGPL-3.0-only AND MIT
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- OPF editing is adapted from Rebind (MIT); see LICENSES.md.
-- The package document's metadata: parse, read, edit and compare with a draft.
local XML = require("modules/library/metadata/vendor/slaxdom")
local trim = require("common/core/utils").trim

local DC_NS = "http://purl.org/dc/elements/1.1/"
local OPF_NS = "http://www.idpf.org/2007/opf"

local TEXT_FIELDS = {
    title = "title",
    language = "language",
    publisher = "publisher",
    description = "description",
}

local function is_element(node)
    return type(node) == "table" and node.type == "element"
end

local function child_elements(element)
    local children = {}
    for _i, child in ipairs(element.kids or {}) do
        if is_element(child) then children[#children + 1] = child end
    end
    return children
end

local function attr_get(element, name)
    return element.attr and element.attr[name]
end

local function attr_set(element, name, value)
    element.attr = element.attr or {}
    element.attr[name] = value
    for _i, attribute in ipairs(element.attr) do
        local full_name = attribute.nsPrefix
            and attribute.nsPrefix .. ":" .. attribute.name or attribute.name
        if full_name == name then
            attribute.value = value
            return
        end
    end
    element.attr[#element.attr + 1] = {
        type = "attribute",
        name = name,
        value = value,
    }
end

local function node_text(element)
    local parts = {}
    for _i, child in ipairs(element.kids or {}) do
        if child.type == "text" then parts[#parts + 1] = child.value end
    end
    return table.concat(parts)
end

local function set_node_text(element, value)
    element.kids = { { type = "text", name = "#text", value = value } }
end

local function new_element(name, prefix, attrs, text, namespace)
    local element = {
        type = "element",
        name = name,
        nsPrefix = prefix,
        nsURI = namespace,
        kids = {},
        attr = {},
    }
    for _i, attribute in ipairs(attrs or {}) do
        attr_set(element, attribute[1], attribute[2])
    end
    if text ~= nil then set_node_text(element, text) end
    return element
end

local function new_meta(metadata, attrs, text)
    return new_element("meta", metadata.nsPrefix, attrs, text,
        metadata.nsURI or OPF_NS)
end

local function append_child(parent, child)
    parent.kids[#parent.kids + 1] = {
        type = "text",
        name = "#text",
        value = "\n    ",
    }
    parent.kids[#parent.kids + 1] = child
end

local function is_dc(element, local_name)
    return is_element(element) and element.name == local_name
        and (element.nsURI == DC_NS or element.nsPrefix == "dc")
end

local function is_meta(element)
    return is_element(element) and element.name == "meta"
end

local function find_metadata(package)
    for _i, element in ipairs(child_elements(package)) do
        if element.name == "metadata" then return element end
    end
end

local function ensure_dc_prefix(metadata)
    for _i, element in ipairs(child_elements(metadata)) do
        if element.nsURI == DC_NS and element.nsPrefix then
            return element.nsPrefix
        end
    end
    for _i, attribute in ipairs(metadata.attr or {}) do
        if attribute.value == DC_NS then
            if attribute.nsPrefix == "xmlns" then return attribute.name end
            local prefix = attribute.name and attribute.name:match("^xmlns:(.+)$")
            if prefix then return prefix end
        end
    end
    attr_set(metadata, "xmlns:dc", DC_NS)
    return "dc"
end

local function first_dc(metadata, local_name)
    for _i, element in ipairs(child_elements(metadata)) do
        if is_dc(element, local_name) then return element end
    end
end

local function dc_elements(metadata, local_name)
    local found = {}
    for _i, element in ipairs(child_elements(metadata)) do
        if is_dc(element, local_name) then found[#found + 1] = element end
    end
    return found
end

local function remove_elements(metadata, removed)
    local kept = {}
    local removed_ids = {}
    for _i, child in ipairs(metadata.kids or {}) do
        if removed[child] then
            local id = attr_get(child, "id")
            if id and id ~= "" then removed_ids["#" .. id] = true end
        else
            kept[#kept + 1] = child
        end
    end
    if next(removed_ids) then
        local without_refinements = {}
        for _i, child in ipairs(kept) do
            local remove = is_meta(child) and removed_ids[attr_get(child, "refines")] == true
            if not remove then without_refinements[#without_refinements + 1] = child end
        end
        kept = without_refinements
    end
    metadata.kids = kept
end

local function remove_dc(metadata, local_name)
    local removed = {}
    for _i, element in ipairs(dc_elements(metadata, local_name)) do
        removed[element] = true
    end
    remove_elements(metadata, removed)
end

local function set_dc_text(metadata, local_name, prefix, value)
    local element = first_dc(metadata, local_name)
    if element then
        set_node_text(element, value)
    else
        append_child(metadata, new_element(local_name, prefix, nil, value, DC_NS))
    end
end

local function set_dc_list(metadata, local_name, prefix, values)
    local existing = dc_elements(metadata, local_name)
    for index, value in ipairs(values) do
        if existing[index] then
            set_node_text(existing[index], value)
        else
            append_child(metadata, new_element(local_name, prefix, nil, value, DC_NS))
        end
    end
    local removed = {}
    for index = #values + 1, #existing do removed[existing[index]] = true end
    if next(removed) then remove_elements(metadata, removed) end
end

local function author_creators(metadata)
    local refined_roles = {}
    for _i, element in ipairs(child_elements(metadata)) do
        if is_meta(element) and attr_get(element, "property") == "role" then
            local refines = attr_get(element, "refines")
            local role = trim(node_text(element)):lower()
            if refines and role ~= "" then
                local state = refined_roles[refines] or {}
                state.author = state.author or role == "aut"
                refined_roles[refines] = state
            end
        end
    end

    local authors = {}
    for _i, element in ipairs(dc_elements(metadata, "creator")) do
        local role = attr_get(element, "opf:role") or attr_get(element, "role")
        local is_author
        if role and trim(role) ~= "" then
            is_author = trim(role):lower() == "aut"
        else
            local id = attr_get(element, "id")
            local refined = id and refined_roles["#" .. id]
            is_author = refined == nil or refined.author == true
        end
        if is_author then authors[#authors + 1] = element end
    end
    return authors
end

local function set_authors(metadata, prefix, values)
    local existing = author_creators(metadata)
    for index, value in ipairs(values) do
        if existing[index] then
            set_node_text(existing[index], value)
        else
            append_child(metadata, new_element("creator", prefix, nil, value, DC_NS))
        end
    end
    local removed = {}
    for index = #values + 1, #existing do removed[existing[index]] = true end
    if next(removed) then remove_elements(metadata, removed) end
end

local function remove_meta(metadata, predicate)
    local removed = {}
    for _i, element in ipairs(child_elements(metadata)) do
        if is_meta(element) and predicate(element) then removed[element] = true end
    end
    if next(removed) then remove_elements(metadata, removed) end
end

local function find_meta(metadata, predicate)
    for _i, element in ipairs(child_elements(metadata)) do
        if is_meta(element) and predicate(element) then return element end
    end
end

local function format_index(value)
    if value == nil or value == "" then return nil end
    local number = tonumber(value)
    if number and number == math.floor(number) then return tostring(math.floor(number)) end
    return number and string.format("%.15g", number) or tostring(value)
end

local function set_calibre_series(metadata, name, index)
    remove_meta(metadata, function(element)
        local meta_name = attr_get(element, "name")
        return meta_name == "calibre:series" or meta_name == "calibre:series_index"
    end)
    append_child(metadata, new_meta(metadata, {
        { "name", "calibre:series" },
        { "content", name },
    }))
    local rendered_index = format_index(index)
    if rendered_index then
        append_child(metadata, new_meta(metadata, {
            { "name", "calibre:series_index" },
            { "content", rendered_index },
        }))
    end
end

local function series_collections(metadata)
    local collections = {}
    local by_refines = {}
    for _i, element in ipairs(child_elements(metadata)) do
        if is_meta(element) and attr_get(element, "property") == "belongs-to-collection" then
            local item = { element = element, id = attr_get(element, "id") }
            collections[#collections + 1] = item
            if item.id and item.id ~= "" then by_refines["#" .. item.id] = item end
        end
    end
    for _i, element in ipairs(child_elements(metadata)) do
        if is_meta(element) then
            local item = by_refines[attr_get(element, "refines")]
            if item and attr_get(element, "property") == "collection-type" then
                item.has_type = true
                item.is_series = trim(node_text(element)):lower() == "series"
                item.type_element = element
            elseif item and attr_get(element, "property") == "group-position" then
                item.position_element = element
            end
        end
    end
    return collections
end

local function unique_series_id(metadata)
    local used = {}
    for _i, element in ipairs(child_elements(metadata)) do
        local id = attr_get(element, "id")
        if id then used[id] = true end
    end
    local base = "zen-metadata-series"
    local candidate = base
    local suffix = 2
    while used[candidate] do
        candidate = base .. "-" .. suffix
        suffix = suffix + 1
    end
    return candidate
end

local function set_epub3_series(metadata, name, index)
    local selected
    for _i, collection in ipairs(series_collections(metadata)) do
        if collection.is_series then
            selected = collection
            break
        end
    end
    if not selected then
        local id = unique_series_id(metadata)
        local collection = new_meta(metadata, {
            { "property", "belongs-to-collection" },
            { "id", id },
        }, name)
        append_child(metadata, collection)
        selected = { element = collection, id = id, is_series = true }
    else
        if not selected.id or selected.id == "" then
            selected.id = unique_series_id(metadata)
            attr_set(selected.element, "id", selected.id)
        end
        set_node_text(selected.element, name)
    end

    local refines = "#" .. selected.id
    if selected.type_element then
        set_node_text(selected.type_element, "series")
    else
        append_child(metadata, new_meta(metadata, {
            { "refines", refines },
            { "property", "collection-type" },
        }, "series"))
    end

    local rendered_index = format_index(index)
    if rendered_index then
        if selected.position_element then
            set_node_text(selected.position_element, rendered_index)
        else
            append_child(metadata, new_meta(metadata, {
                { "refines", refines },
                { "property", "group-position" },
            }, rendered_index))
        end
    else
        remove_meta(metadata, function(element)
            return attr_get(element, "refines") == refines
                and attr_get(element, "property") == "group-position"
        end)
    end
end

local function clear_series(metadata)
    remove_meta(metadata, function(element)
        local name = attr_get(element, "name")
        return name == "calibre:series" or name == "calibre:series_index"
    end)
    local removed = {}
    local fallback
    for _i, collection in ipairs(series_collections(metadata)) do
        if collection.is_series then
            removed[collection.element] = true
        elseif not collection.has_type and not fallback then
            fallback = collection
        end
    end
    if fallback then removed[fallback.element] = true end
    if next(removed) then remove_elements(metadata, removed) end
end

local function read_series(metadata)
    local calibre = find_meta(metadata, function(element)
        return attr_get(element, "name") == "calibre:series"
    end)
    if calibre then
        local index = find_meta(metadata, function(element)
            return attr_get(element, "name") == "calibre:series_index"
        end)
        return attr_get(calibre, "content"), index and attr_get(index, "content")
    end

    local fallback
    for _i, collection in ipairs(series_collections(metadata)) do
        if not collection.has_type then fallback = fallback or collection end
        if collection.is_series then
            return node_text(collection.element),
                collection.position_element and node_text(collection.position_element)
        end
    end
    if fallback then
        return node_text(fallback.element),
            fallback.position_element and node_text(fallback.position_element)
    end
end

local function isbn_digits(value)
    if type(value) ~= "string" then return nil end
    return value:upper():gsub("[^0-9X]", "")
end

local function valid_isbn10(value)
    if #value ~= 10 or not value:match("^%d%d%d%d%d%d%d%d%d[%dX]$") then return false end
    local sum = 0
    for index = 1, 10 do
        local char = value:sub(index, index)
        local digit = char == "X" and 10 or tonumber(char)
        sum = sum + digit * (11 - index)
    end
    return sum % 11 == 0
end

local function valid_isbn13(value)
    if #value ~= 13 or not value:match("^%d+$") then return false end
    local sum = 0
    for index = 1, 13 do
        local weight = index % 2 == 0 and 3 or 1
        sum = sum + tonumber(value:sub(index, index)) * weight
    end
    return sum % 10 == 0
end

local function normalize_isbn(value)
    local digits = isbn_digits(value)
    if not digits then return nil end
    if valid_isbn13(digits) or valid_isbn10(digits) then return digits end
end

local function isbn_identifier(element)
    if not is_dc(element, "identifier") then return false end
    if normalize_isbn(node_text(element)) then return true end
    local scheme = attr_get(element, "scheme")
    if type(scheme) == "string" and scheme:lower() == "isbn" then return true end
    return node_text(element):lower():find("isbn", 1, true) ~= nil
end

local function read_isbn(metadata)
    local isbn10
    for _i, element in ipairs(child_elements(metadata)) do
        if is_dc(element, "identifier") then
            local value = normalize_isbn(node_text(element))
            if value and #value == 13 then return value end
            if value then isbn10 = isbn10 or value end
        end
    end
    return isbn10
end

local function set_isbn(package, metadata, prefix, value)
    local identifiers = {}
    for _i, element in ipairs(child_elements(metadata)) do
        if isbn_identifier(element) then identifiers[#identifiers + 1] = element end
    end
    if value ~= "" then
        if #identifiers == 0 then
            append_child(metadata,
                new_element("identifier", prefix, nil, "urn:isbn:" .. value, DC_NS))
        else
            for _i, element in ipairs(identifiers) do set_node_text(element, value) end
        end
        return true
    end

    local unique_id = attr_get(package, "unique-identifier")
    for _i, element in ipairs(identifiers) do
        if unique_id and attr_get(element, "id") == unique_id then
            return nil, "the ISBN is this EPUB's required unique identifier and cannot be removed"
        end
    end
    local removed = {}
    for _i, element in ipairs(identifiers) do removed[element] = true end
    if next(removed) then remove_elements(metadata, removed) end
    return true
end

local function parse_opf(xml)
    local ok, document = pcall(XML.dom, XML, xml)
    if not ok or not document or not document.root or document.root.name ~= "package" then
        return nil, nil, "could not parse the EPUB package document"
    end
    local metadata = find_metadata(document.root)
    if not metadata then return nil, nil, "the EPUB package has no metadata element" end
    return document, metadata
end

local function metadata_from_dom(metadata)
    local authors = {}
    local genres = {}
    local author_elements = {}
    for _i, element in ipairs(author_creators(metadata)) do author_elements[element] = true end
    for _i, element in ipairs(child_elements(metadata)) do
        if author_elements[element] then
            authors[#authors + 1] = node_text(element)
        elseif is_dc(element, "subject") then
            genres[#genres + 1] = node_text(element)
        end
    end
    local series_name, series_index = read_series(metadata)
    return {
        title = first_dc(metadata, "title") and node_text(first_dc(metadata, "title")) or nil,
        authors = authors,
        series_name = series_name,
        series_index = series_index,
        genres = genres,
        language = first_dc(metadata, "language") and node_text(first_dc(metadata, "language")) or nil,
        publisher = first_dc(metadata, "publisher") and node_text(first_dc(metadata, "publisher")) or nil,
        description = first_dc(metadata, "description") and node_text(first_dc(metadata, "description")) or nil,
        isbn = read_isbn(metadata),
    }
end

local function normalize_list(value, field)
    if type(value) ~= "table" then return nil, field .. " must be a list" end
    local normalized = {}
    for index, item in ipairs(value) do
        if type(item) ~= "string" then
            return nil, field .. " item " .. index .. " must be text"
        end
        item = trim(item)
        if item ~= "" then normalized[#normalized + 1] = item end
    end
    return normalized
end

local function normalize_draft(draft)
    if type(draft) ~= "table" then return nil, nil, "metadata draft must be a table" end
    local values, present = {}, {}
    for key in pairs(TEXT_FIELDS) do
        local value = rawget(draft, key)
        if value ~= nil then
            if type(value) ~= "string" then return nil, nil, key .. " must be text" end
            values[key] = trim(value)
            present[key] = true
        end
    end
    for _i, key in ipairs({ "authors", "genres" }) do
        if rawget(draft, key) ~= nil then
            local list, err = normalize_list(draft[key], key)
            if not list then return nil, nil, err end
            values[key] = list
            present[key] = true
        end
    end
    if rawget(draft, "series_name") ~= nil then
        if type(draft.series_name) ~= "string" then
            return nil, nil, "series_name must be text"
        end
        values.series_name = trim(draft.series_name)
        present.series_name = true
    end
    if rawget(draft, "series_index") ~= nil then
        local rendered = trim(tostring(draft.series_index))
        if rendered ~= "" then
            local number = tonumber(rendered)
            if not number or number ~= number or number == math.huge or number == -math.huge then
                return nil, nil, "series_index must be a finite number"
            end
            values.series_index = format_index(number)
        end
        present.series_index = true
    end
    if rawget(draft, "isbn") ~= nil then
        if type(draft.isbn) ~= "string" then return nil, nil, "isbn must be text" end
        local raw = trim(draft.isbn)
        if raw == "" then
            values.isbn = ""
        else
            values.isbn = normalize_isbn(raw)
            if not values.isbn then return nil, nil, "isbn must be a valid ISBN-10 or ISBN-13" end
        end
        present.isbn = true
    end
    return values, present
end

local function edit_opf(opf_xml, values, present)
    local document, metadata, err = parse_opf(opf_xml)
    if not document then return nil, err end
    local prefix = ensure_dc_prefix(metadata)

    for key, local_name in pairs(TEXT_FIELDS) do
        if present[key] then
            if values[key] == "" then
                remove_dc(metadata, local_name)
            else
                set_dc_text(metadata, local_name, prefix, values[key])
            end
        end
    end
    if present.authors then set_authors(metadata, prefix, values.authors) end
    if present.genres then set_dc_list(metadata, "subject", prefix, values.genres) end

    if present.series_name or present.series_index then
        local current_name, current_index = read_series(metadata)
        local name = present.series_name and values.series_name or current_name
        local index = present.series_index and values.series_index or current_index
        if not name or name == "" then
            clear_series(metadata)
        else
            set_calibre_series(metadata, name, index)
            local version = tonumber((attr_get(document.root, "version") or ""):match("^%d+"))
            if version and version >= 3 then
                set_epub3_series(metadata, name, index)
            end
        end
    end
    if present.isbn then
        local ok
        ok, err = set_isbn(document.root, metadata, prefix, values.isbn)
        if not ok then return nil, err end
    end

    local ok, serialized = pcall(XML.xml, XML, document)
    if not ok or type(serialized) ~= "string" then
        return nil, "could not serialize the edited EPUB package"
    end
    return serialized
end

local function same_list(left, right)
    if type(left) ~= "table" or type(right) ~= "table" or #left ~= #right then return false end
    for index = 1, #left do
        if left[index] ~= right[index] then return false end
    end
    return true
end

local function normalized_text(value)
    return value == nil and "" or tostring(value)
end

local function expected_matches(actual, values, present, allow_series_fallback_after_clear)
    for key in pairs(TEXT_FIELDS) do
        if present[key] and normalized_text(actual[key]) ~= normalized_text(values[key]) then
            return false
        end
    end
    if present.authors and not same_list(actual.authors, values.authors) then return false end
    if present.genres and not same_list(actual.genres, values.genres) then return false end
    local clearing_series = allow_series_fallback_after_clear
        and present.series_name and normalized_text(values.series_name) == ""
    if present.series_name and not clearing_series
            and normalized_text(actual.series_name) ~= normalized_text(values.series_name) then
        return false
    end
    if present.series_index and not clearing_series
            and normalized_text(format_index(actual.series_index))
                ~= normalized_text(format_index(values.series_index)) then
        return false
    end
    if present.isbn and normalized_text(actual.isbn) ~= normalized_text(values.isbn) then
        return false
    end
    return true
end

local function has_changes(actual, values, present)
    return not expected_matches(actual, values, present)
end

return {
    attr_get = attr_get, child_elements = child_elements, edit_opf = edit_opf,
    expected_matches = expected_matches, has_changes = has_changes, metadata_from_dom = metadata_from_dom,
    normalize_draft = normalize_draft, parse_opf = parse_opf,
}
