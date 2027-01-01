-- Rebinds native hosts and restores only the layout, artwork and hooks owned by docking.
local Components = require("src/core/components")
local Sprites = require("src/core/sprites")
local TabLayout = require("src/nis/native_tab_layout")
local Divider = require("src/nis/native_divider")
local NativeHeader = require("src/nis/native_header")
local Overflow = require("src/nis/native_overflow")
local Split = require("src/nis/native_split")

local NativeReconcile = {}

function NativeReconcile.new(Host, View, Sort, byFrame, actions)
    local art = Sprites.NIS_PANEL
    local warn = actions.warn
    local positions = { "x", "y", "xParentPc", "yParentPc", "xSelfPc", "ySelfPc" }
    local sizes = { "width", "height", "widthParentPc", "heightParentPc" }
    local hostFields = {
        "frame",
        "content",
        "scroll",
        "tabs",
        "backdrop",
        "border",
        "background",
        "tabControls",
        "backgrounds",
        "children",
        "nativeLayout",
        "nativeByKey",
        "previewIncoming",
        "previewSource",
        "previewTargetX",
        "previewTargetY",
    }

    local identity = Host.identity
    local component = Host.component
    local same = Host.same
    local live = Host.live
    local applyLayout = Host.applyLayout
    local spriteID = Host.spriteID
    local tabBand = Host.tabBand
    local capture = Host.capture
    local familiarRootsFor = Host.familiarRootsFor
    local discover = Host.discover
    local related = Host.related
    local selectedFrame = Host.selectedFrame
    local HEIGHT = Host.HEIGHT
    local SEAM = Host.SEAM
    local restoreFlag = View.restoreFlag
    local conceal = View.conceal
    local restoreArtwork = View.restoreArtwork
    local nativePage = View.nativePage
    local borrow = View.borrow
    local ownSprite = View.ownSprite
    local destroyTab = View.destroyTab
    local makeVisual = View.makeVisual
    local newTab = View.newTab
    local raiseGroup = View.raiseGroup
    local stopSortInputs = Sort.stopSortInputs
    local subscribeHost = Sort.subscribeHost
    local releaseObservers = Sort.releaseObservers

    local function observeStrip(group, host)
        -- A standalone frame routes input through PrettyUI's replacement tab.
        -- The client can clear the hidden native strip at any time.
        if not host.grouped then return end
        subscribeHost(group, host.tabs)
        for _, child in ipairs(host.children) do
            subscribeHost(group, child)
        end
    end

    local function createHost(group, host, chrome)
        host.flags = {}
        host.nativeSlides = {}
        if host.grouped then TabLayout.track(host.tabs, host.nativeLayout) end
        host.chrome = chrome or Components.new(ui.Layer, group.area, { _categoryPolicy = "auto" })
        host.chromeInterfaceID = group.area.interfaceID
        if not chrome then
            host.chrome.clickthrough, host.chrome.enabled = true, false
            Components.setHidden(host.chrome, true)
        end
        host.overflow = Overflow.new(host, group.area, function(delta)
            if group.dead or group.nativeSort or group.tabDrag then return end
            group.tabScroll = (group.tabScroll or 0) + delta
            group.scrollRequested = true
            if actions.sync(group.members[1]) then raiseGroup(group) end
        end)
        local edit = component(host.spec.EDIT_BLOCK)
        if edit and not same(edit.parent, host.frame) then
            error("native edit layer is outside its frame")
        end
        local function remember(comp)
            if comp then
                host.flags[#host.flags + 1] = {
                    component = comp,
                    key = identity(comp),
                }
            end
        end
        if group.nativeRoots then
            for _, saved in ipairs(group.nativeRoots) do
                remember(saved.component)
            end
        else
            remember(host.content)
        end
        remember(host.scroll)
        remember(edit)
        observeStrip(group, host)
        if group.grouped then
            host.seam = Components.new(ui.Sprite, host.overflow.viewport, { _categoryPolicy = "auto" })
            host.seam.spriteID = art.tabBarTile
            host.seam.isTiling = true
            host.seam.enabled, host.seam.clickthrough = false, true
            Components.setHidden(host.seam, true)
        else
            host.tabBuffer = ownSprite(host.chrome, art.tabBufferTile)
            host.tabBuffer:SetSize(tabBand(host).width, HEIGHT - SEAM)
            host.tabBuffer.isTiling = true
            host.divider = Components.new(ui.Sprite, host.chrome, { _categoryPolicy = "auto" })
            host.divider.spriteID = art.tabBarTile
            host.divider.isTiling = true
            host.divider.enabled, host.divider.clickthrough = false, true
            -- The fill and divider must stay behind the clipped tab artwork.
            host.overflow.viewport:MoveToFront()
            -- The native-page input is created after the first member supplies a
            -- GAME_AREA parent. No client-hidden native tab strip is revealed.
        end
    end

    local function matchingHost(a, b)
        if
            a.key ~= b.key
            or a.owner ~= b.owner
            or a.previewSource ~= b.previewSource
            or a.previewIncoming ~= b.previewIncoming
            or a.grouped ~= b.grouped
            or a.signature ~= b.signature
            or a.used ~= b.used
            or a.nativeIcon ~= b.nativeIcon
            or not same(a.content, b.content)
            or not same(a.scroll, b.scroll)
            or not same(a.tabs, b.tabs)
            or not same(a.backdrop, b.backdrop)
            or #a.backgrounds ~= #b.backgrounds
            or #a.children ~= #b.children
        then
            return false
        end
        if a.children == b.children then return true end
        for i, bg in ipairs(a.backgrounds) do
            if bg.key ~= b.backgrounds[i].key then return false end
        end
        for i, child in ipairs(a.children) do
            if not same(child, b.children[i]) then return false end
        end
        return true
    end

    local function acceptTabRepaint(fresh, previous)
        if not fresh._conflicted then return false end
        if fresh.original[1] ~= previous.original[1] + (previous.correction or 0) then return false end
        for index = 2, #previous.original do
            if fresh.original[index] ~= previous.original[index] then return false end
        end
        fresh._conflicted = false
        return true
    end

    local function releaseFamiliarRoot(saved)
        -- Dismissal can unparent a still-live page rather than
        -- unload it. Release our inset before a later remount.
        local fresh = saved.changed and component(saved.packed)
        if fresh and identity(fresh) == saved.key and fresh.parent == nil then
            saved.component = fresh
            applyLayout(fresh, saved.original)
            Components.setHidden(fresh, saved.hidden)
            saved.changed = false
        end
    end

    local function releaseMissingFamiliarRoots(host, roots, retained)
        for index = #host.flags, 1, -1 do
            local flag = host.flags[index]
            for _, saved in ipairs(roots) do
                if saved.key == flag.key and not retained[saved.key] then
                    releaseFamiliarRoot(saved)
                    table.remove(host.flags, index)
                    break
                end
            end
        end
    end

    local function refreshFamiliarRoots(group, host, roots)
        local currentRoots = familiarRootsFor(host, roots)
        if not currentRoots then error("unrecognized familiar page layout") end
        local unavailable = component(host.spec.EDIT_BLOCK).visible == true
        local availabilityChanged = group.familiarUnavailable ~= unavailable
        group.familiarUnavailable = unavailable
        local retained = {}
        for _, saved in ipairs(currentRoots) do
            retained[saved.key] = true
        end
        releaseMissingFamiliarRoots(host, roots, retained)
        group.nativeRoots = currentRoots
        for _, saved in ipairs(currentRoots) do
            if not saved.changed then
                saved.changed = true -- setters can partially apply before throwing
                applyLayout(saved.component, saved.inset)
                host.flags[#host.flags + 1] = {
                    component = saved.component,
                    key = saved.key,
                }
            elseif availabilityChanged then
                saved.baselineReset = true
            end
        end
        return currentRoots
    end

    local function findRootComponent(roots, key)
        for _, root in ipairs(roots) do
            if key == root.key then return root.component end
        end
    end

    local function refreshConcealment(group, host)
        local roots = group.nativeRoots
        if roots and host.spec.name == "TOPLEVEL_V2__LORE_WINDOW" then
            roots = refreshFamiliarRoots(group, host, roots)
        elseif roots then
            for _, saved in ipairs(roots) do
                local fresh = component(saved.packed)
                if not fresh or identity(fresh) ~= saved.key or not same(fresh.parent, host.content) then
                    error("native content root retired")
                end
                saved.component = fresh
            end
        end
        local edit = component(host.spec.EDIT_BLOCK)
        local contentKey, scrollKey, editKey = identity(host.content), identity(host.scroll), identity(edit)
        for _, saved in ipairs(host.flags) do
            local fresh = roots and findRootComponent(roots, saved.key)
            if not fresh then
                if saved.key == contentKey then
                    fresh = host.content
                elseif saved.key == scrollKey then
                    fresh = host.scroll
                elseif saved.key == editKey then
                    fresh = edit
                end
            end
            if not fresh then error("native concealment component retired") end
            saved.component = fresh
        end
    end

    -- Equal public IDs establish membership, not a native object's lifetime.
    -- Always adopt the current lookup handles, including unchanged-ID rebuilds.
    local function refreshHost(group, host, current)
        -- Native drag previews repaint one child at a time. Its original
        -- anchors still own the mixed slot even on consecutive Draws.
        local newRow = current.nativeLayout ~= host.nativeLayout
        if newRow and current.nativeLayout then
            for _, fresh in ipairs(current.nativeLayout) do
                local previous = host.nativeByKey[fresh.key]
                local reset = acceptTabRepaint(fresh, previous)
                if (reset or fresh.offset ~= previous.offset) and current.frame.visibleGlobal then
                    group.paintPending = true
                end
            end
        end
        if Divider.changed(host) and current.frame.visibleGlobal then group.paintPending = true end
        for _, field in ipairs(hostFields) do
            host[field] = current[field]
        end
        if host.grouped and (newRow or group.lockTransition) then
            TabLayout.track(host.tabs, host.nativeLayout, current.previewIncoming or group.lockTransition ~= nil)
        end
        if host.overflow then host.overflow.host = host end
        refreshConcealment(group, host)
        local artwork = group.artwork
        if artwork and artwork.host == host then
            for _, bg in ipairs(host.backgrounds) do
                if bg.key == artwork.key then
                    artwork.component = bg.component
                    break
                end
            end
        end
        observeStrip(group, host)
    end

    local function sameLayout(target, saved)
        local pos, size = target.position, target.size
        local matches = true
        for index, field in ipairs(positions) do
            local value = pos[field]
            if type(value) ~= "number" then return nil end
            if value ~= saved[index] then matches = false end
        end
        for index, field in ipairs(sizes) do
            local value = size[field]
            if type(value) ~= "number" then return nil end
            if value ~= saved[index + 6] then matches = false end
        end
        return matches
    end

    local function nativeIconAt(host, index)
        if not host.grouped and index == 1 then return host.nativeIcon end
        local bg = host.backgrounds[index]
        return bg and bg.icon
    end

    -- Removing the incoming page from both rows must leave the same ordered peers.
    local function matchesReturn(previous, host, icon)
        local count = previous.grouped and #previous.backgrounds or 1
        if #host.backgrounds < count or #host.backgrounds > count + 1 then return false end
        local index, seen = 1, false
        for _, bg in ipairs(host.backgrounds) do
            if bg.icon == icon then
                if seen then return false end
                seen = true
            else
                if nativeIconAt(previous, index) == icon then index = index + 1 end
                if nativeIconAt(previous, index) ~= bg.icon then return false end
                index = index + 1
            end
        end
        if nativeIconAt(previous, index) == icon then index = index + 1 end
        return seen and index > count
    end

    local function confirmsJoin(group, found, host, preferred)
        if not host.grouped or byFrame[host.key] == group then return false end
        for _, other in ipairs(found) do
            if group.frames[other.key] and related(host, other) then return true end
        end
        if byFrame[host.key] then return false end
        -- The returned page can be selected before resident copies repaint.
        local icon = group.departed and group.departed[host.key]
        return icon
            and host.frame.x == preferred.chrome.x
            and host.frame.y == preferred.chrome.y
            and matchesReturn(preferred, host, icon)
    end

    local function incomingAnchor(group, found)
        local incoming
        for _, host in ipairs(found) do
            if
                host.previewIncoming
                and host.frame.visibleGlobal
                and (not byFrame[host.key] or byFrame[host.key] == group)
            then
                if incoming then return nil end
                incoming = host
            end
        end
        return incoming
    end

    local function visibleAnchor(group, found, preferred)
        local visible
        for _, host in ipairs(found) do
            local resident = group.frames[host.key]
            if
                resident
                and host.frame.visibleGlobal
                and (host.grouped or not group.grouped)
                and (host.key ~= group.incomingPreview or host.previewIncoming)
            then
                if host.key == preferred.key and (not group.incomingPreview or host.previewIncoming) then
                    return host
                end
                if not visible or not resident.sortPending then visible = host end
            end
        end
        return visible
    end

    local function ordinaryAnchor(group, found, preferred)
        local anchor = incomingAnchor(group, found) or visibleAnchor(group, found, preferred)
        if anchor then return anchor end
        for _, host in ipairs(found) do
            if host.frame.visibleGlobal and confirmsJoin(group, found, host, preferred) then
                return host
            end
        end
        return nil
    end

    local function retainFrame(group, saved, captured, anchor, split, oldSignature)
        if not captured then
            if split and split.away[saved.key] then return false end
            local frame = component(saved.spec.frame)
            return frame and identity(frame) == saved.key and same(frame.parent, group.area) and not frame.visibleGlobal
        end
        if related(anchor, captured) then
            saved.sortPending = nil
            return true
        end
        -- A painted second copy is not another overlay target, but its identity
        -- still belongs to the nest while the client hands off the selected page.
        if
            anchor.grouped
            and captured.grouped
            and captured.signature == anchor.signature
            and captured.frame.x == anchor.frame.x
            and captured.frame.y == anchor.frame.y
        then
            saved.sortPending = nil
            return true
        end
        if
            group.incomingPreview
            and group.previewPeers
            and group.previewPeers[saved.key]
            and captured.grouped
            and (captured.signature == group.previewBase.signature or captured.signature == anchor.signature)
        then
            saved.sortPending = true
            return true
        end
        if captured.frame.visibleGlobal then
            saved.sortPending = nil
            return false
        end
        if
            captured.signature == oldSignature
            or anchor.signature == oldSignature and Split.reducedRow(anchor, captured)
        then
            saved.sortPending = true
        end
        return saved.sortPending
    end

    -- A hidden frame can lose its row until that native page is selected after
    -- the world map closes. Keep proven membership independently of renderable
    -- rows, without retaining stale native handles. A captured incompatible row
    -- still establishes a real split; missing/unparented frames are retired.
    local function reconcileMembership(group, found, anchor, hosts, preferred, split)
        local membershipChanged = false
        local oldSignature = anchor.frame.visibleGlobal and preferred.signature
        for key, saved in pairs(group.frames) do
            local captured
            for _, host in ipairs(found) do
                if host.key == key then
                    captured = host
                    break
                end
            end
            if not retainFrame(group, saved, captured, anchor, split, oldSignature) then
                if split and (split.away[key] or captured and not captured.grouped) then
                    group.departed = group.departed or {}
                    group.departed[key] = split.backgrounds[split.index].icon
                end
                group.frames[key] = nil
                membershipChanged = true
                if byFrame[key] == group then byFrame[key] = nil end
            end
        end
        for _, host in ipairs(hosts) do
            if group.departed and not host.previewIncoming then group.departed[host.key] = nil end
            if not group.frames[host.key] then
                group.frames[host.key] = { key = host.key, spec = host.spec }
                membershipChanged = true
            end
            byFrame[host.key] = group
        end
        return membershipChanged
    end

    local function adoptStandalone(group, host)
        local roots = Host.nativeRootsFor(host)
        if not roots then error("remaining native page has no compatible standalone content") end
        group.grouped, group.nativeRoots = false, roots
        for _, root in ipairs(roots) do
            root.changed = true
            applyLayout(root.component, root.inset)
        end
    end

    local function insetRoot(saved, host, edit)
        local fresh = component(saved.packed)
        if not fresh then return nil end
        if same(fresh.parent, host.content) and identity(fresh) == saved.key then return fresh end
        if not same(fresh, edit) then return nil end
        -- Familiar placeholders are dynamic children of the packed edit layer.
        local root
        edit:IterateDynamicComponents(function(child)
            if same(child.parent, edit) and identity(child) == saved.key then
                root = child
                return true
            end
            return false
        end)
        return root
    end

    local function releaseStandaloneInset(group, host)
        local edit = component(host.spec.EDIT_BLOCK)
        for _, saved in ipairs(group.nativeRoots) do
            local fresh = insetRoot(saved, host, edit)
            if fresh and sameLayout(fresh, saved.inset) then applyLayout(fresh, saved.original) end
        end
        group.nativeRoots, group.familiarUnavailable, group.grouped = nil, nil, true
    end

    local function previewSettled(group, anchor, found)
        if not group.incomingPreview or not anchor.previewIncoming then return false end
        local source = anchor.backgrounds[anchor.previewSource]
        local icon = source and anchor.nativeByKey[source.iconKey]
        if
            not source
            or source.component.x ~= source.layout.x
            or not icon
            or icon.component.x ~= source.layout.x + math.floor((source.layout.width - 24) / 2)
        then
            return false
        end
        for _, peer in ipairs(found) do
            if group.previewPeers[peer.key] and peer.frame.visibleGlobal then return false end
        end
        return true
    end

    local function replaceFound(found, anchor)
        for index, host in ipairs(found) do
            if host.key == anchor.key then
                found[index] = anchor
                return
            end
        end
    end

    local function updatePreview(group, preferred, anchor, found)
        if previewSettled(group, anchor, found) then
            TabLayout.rebase(anchor.tabs, anchor.nativeLayout)
            local settled = capture(anchor.spec, group.area, true)
            if settled then
                group.incomingPreview = nil
                anchor = settled
                replaceFound(found, anchor)
            end
        end
        if not anchor.previewIncoming then
            group.incomingPreview, group.previewBase, group.previewPeers, group.previewAfter = nil, nil, nil, nil
            return anchor
        end
        if not group.incomingPreview then
            -- Keep resident order, not the moving row's provisional order.
            group.previewBase = {
                owner = preferred.owner,
                grouped = true,
                backgrounds = preferred.backgrounds,
                signature = preferred.signature,
                candidate = anchor.key,
                previewTargetX = anchor.frame.x,
                previewTargetY = anchor.frame.y,
            }
            group.previewPeers = {}
            for key in pairs(group.frames) do
                group.previewPeers[key] = true
            end
        end
        group.incomingPreview = anchor.key
        if group.active then nativePage(group) end
        return anchor
    end

    -- A stable nest needn't rediscover other windows, but its live native
    -- children can be replaced without a release, resize or selection event.
    local function refreshResidents(group, preferred)
        if group.split or group.incomingPreview or group.lockTransition or group.transient then return false end
        local hosts = group.hosts
        local expected = preferred.grouped and #preferred.backgrounds or 1
        if #hosts ~= expected then return false end
        local members = 0
        for _, frame in pairs(group.frames) do
            if frame.sortPending then return false end
            members = members + 1
        end
        if members ~= expected then return false end
        local checked = {}
        for index, host in ipairs(hosts) do
            local ok, current = pcall(capture, host.spec, group.area, true, nil, host)
            if not ok or not current then return false end
            if current.frame.visibleGlobal ~= (index == group.current) or not matchingHost(host, current) then
                return false
            end
            checked[index] = current
        end
        if Host.incomingPreview(group, preferred) then return false end
        for index, host in ipairs(hosts) do
            refreshHost(group, host, checked[index])
        end
        return true
    end

    local function prepareRebuild(group, anchor, preferred)
        local oldTabs, oldOverflows, nativeTabs = {}, {}, {}
        restoreArtwork(group)
        for _, host in ipairs(group.hosts) do
            if host.grouped then
                Divider.restore(host)
                TabLayout.restore(host.tabs)
            end
            if host.overflow then host.overflow:Restore() end
            for _, flag in ipairs(host.flags) do
                restoreFlag(group, flag)
            end
        end
        if group.grouped and not anchor.grouped then adoptStandalone(group, anchor) end
        if not group.grouped and anchor.grouped then releaseStandaloneInset(group, preferred) end
        releaseObservers(group)
        for _, panel in ipairs(group.members) do
            local tabs = {}
            for i, host in ipairs(group.hosts) do
                tabs[host.key] = group.bindings[panel].tabs[i]
            end
            oldTabs[panel] = tabs
        end
        for _, host in ipairs(group.hosts) do
            NativeHeader.destroy(Host, group, host)
            if host.overflow then oldOverflows[#oldOverflows + 1] = host.overflow end
            if not group.frames[host.key] then byFrame[host.key] = nil end
            nativeTabs[host.key] = host.nativeTab
            for _, key in ipairs({ "tabBuffer", "seam", "divider" }) do
                Components.destroy(host[key], key == "seam" and host.owner or host.chromeInterfaceID)
                host[key] = nil
            end
        end
        return oldTabs, oldOverflows, nativeTabs
    end

    local function rebuildHosts(group, hosts, previous, preferred)
        group.current = nil
        group.hosts = hosts
        for i, host in ipairs(hosts) do
            local fresh = capture(host.spec, group.area, true, host.previewIncoming and group.previewBase)
            if not fresh or fresh.key ~= host.key then error("native row changed during tab restoration") end
            hosts[i] = fresh
        end
        for i, host in ipairs(hosts) do
            byFrame[host.key] = group
            if host.key == preferred.key then group.current = i end
            createHost(group, host, previous[host.key] and previous[host.key].chrome)
            previous[host.key] = nil -- its chrome was reused; only removed rows remain
        end
        group.current = group.current or selectedFrame(group) or 1
    end

    local function rebuildMemberTab(group, panel, host, tabs)
        local tab = tabs[host.key]
        if tab then
            Components.destroy(tab.visual, tab.frameID)
            makeVisual(tab, host, panel.tabIcon or art.defaultIcon)
            tabs[host.key] = nil
        else
            tab = newTab(group, host, panel, panel.tabIcon or art.defaultIcon, false)
        end
        return tab
    end

    local function rebuildTabs(group, hosts, oldTabs, nativeTabs)
        for _, panel in ipairs(group.members) do
            local binding, tabs = group.bindings[panel], oldTabs[panel]
            local updated = {}
            for i, host in ipairs(hosts) do
                updated[i] = rebuildMemberTab(group, panel, host, tabs)
            end
            binding.tabs = updated
            for _, tab in pairs(tabs) do
                destroyTab(tab)
            end
        end
        for _, host in ipairs(hosts) do
            local tab = nativeTabs[host.key]
            if tab and not group.grouped then
                Components.destroy(tab.visual, tab.frameID)
                makeVisual(tab, host, host.nativeIcon)
                host.nativeTab = tab
                nativeTabs[host.key] = nil
            elseif not group.grouped then
                host.nativeTab = newTab(group, host, group.members[1], host.nativeIcon, true)
            end
        end
        for _, tab in pairs(nativeTabs) do
            destroyTab(tab)
        end
    end

    local function restoreActiveAfterRebuild(group, hosts, active)
        if not active or group.pending then return end
        local current = selectedFrame(group)
        if current then
            local host = hosts[current]
            if group.grouped then borrow(group, host) end
            conceal(group, host)
            group.needsConceal = nil
        else
            group.needsConceal = true
        end
    end

    local function selectAnchor(group, found, preferred)
        local split = group.split
        if not split then
            local staying, released, partial = Split.afterRelease(group, found, preferred)
            if partial == "one-frame" then
                -- Draw may run more than once per tick. Bound the wait in case
                -- the other pages were closed instead of being split off.
                local tick = actions.logicSequence()
                group.splitSince = group.splitSince or tick
                if tick - group.splitSince < 4 then return nil end
            else
                group.splitSince = nil
                -- A known peer still has the old or reduced tab row. Do not
                -- discard it just because the selected frame repainted first.
                if partial == "rebuilding" then return nil end
            end
            if not staying then return ordinaryAnchor(group, found, preferred), nil end
            Split.settle(group, staying, true, released)
            return staying, released
        end
        local anchor, removed = Split.anchor(group, found)
        if anchor then
            Split.settle(group, anchor, removed, split)
            if not removed then split = nil end
        end
        return anchor, split
    end

    local function waitingForAnchor(group, split)
        -- Selection can hide every resident before the returned frame appears.
        local waitTicks = 2
        for _, host in pairs(group.frames) do
            local frame = component(host.spec.frame)
            if frame and same(frame.parent, group.area) then
                local tabs = component(host.spec.TABS)
                if split or not frame.visibleGlobal or group.grouped and tabs and tabs.visible then
                    group.missingSince = nil
                    return true
                end
                -- A standalone frame becoming the selected page exposes its
                -- strip before the client finishes inserting the other tabs.
                if tabs and tabs.visible then waitTicks = 8 end
            end
        end
        -- Re-nesting and lock changes can both retire a strip before its
        -- replacement is readable. Draw callbacks must not advance the timeout.
        local tick = actions.logicSequence()
        group.missingSince = group.missingSince or tick
        return tick - group.missingSince < waitTicks
    end

    local function collectHosts(group, found, anchor)
        local hosts, peer = {}, nil
        for _, host in ipairs(found) do
            local handoff = group.selectionHandoff
                and group.frames[host.key]
                and host.grouped
                and host.signature == anchor.signature
                and host.frame.visibleGlobal
                and host.frame.x == anchor.frame.x
                and host.frame.y == anchor.frame.y
            if related(anchor, host) or handoff then
                local owner = byFrame[host.key]
                if owner and owner ~= group and peer and peer ~= owner then return nil end
                if owner and owner ~= group then peer = owner end
                hosts[#hosts + 1] = host
            end
        end
        return hosts, peer
    end

    -- A tab moving between two stacks must leave its plugins behind. Only
    -- absorb a group when the new row accounts for every frame it owned.
    local function mergedCount(group, keys, allowHidden)
        if group.nativeSort or group.split or group.tabDrag or group.incomingPreview or group.attaching then return end
        local count, matched = 0, false
        for key, saved in pairs(group.frames) do
            if keys[key] then
                matched = true
            else
                -- A hidden resident may still paint its old strip. Require
                -- another copy from that stack to confirm the new row.
                local frame = allowHidden and component(saved.spec.frame)
                if not frame or frame.visibleGlobal or not same(frame.parent, group.area) then return end
            end
            count = count + 1
        end
        if matched then return count end
    end

    local function headerSource(group, host, origin)
        local frame = component(host.spec.frame)
        if not frame then return false end
        local at, start = host.chrome.xyGlobal, origin and origin.xyGlobal
        return start and math.abs(at.x - start.x) <= 1 and math.abs(at.y - start.y) <= 1
            or frame.isClicked
            or same(frame.dragConfig.draggedComponent, frame)
            or same(group.area.dragConfig.draggedComponent, frame)
    end

    local function movingHeader(group, host)
        if group.grouped then return false end
        local origin, guided = Host.layoutGuides()
        if not guided then
            group.headerMoving = nil
            return false
        end
        if not group.headerMoving and not headerSource(group, host, origin) then return false end
        group.headerMoving = true
        -- Even a move seen only on Draw can reset the wrapper on release.
        -- Accept only the captured baseline after the guides disappear.
        for _, saved in ipairs(group.nativeRoots) do
            saved.baselineReset = true
        end
        return true
    end

    local function ownsMerge(group, peer, hosts, anchor)
        local _, guided = Host.layoutGuides()
        if guided then return false end
        if not anchor.grouped or anchor.previewIncoming then return false end
        local keys = {}
        for _, host in ipairs(hosts) do
            if host.previewIncoming or host.frame.visibleGlobal and host ~= anchor then return false end
            keys[host.key] = true
        end
        local own, other = mergedCount(group, keys, true), mergedCount(peer, keys, false)
        if not own or not other or own + other ~= #anchor.backgrounds then return false end
        -- Both coordinators can see the same update. Only one rebuilds the
        -- row, irrespective of creation order or which native page is visible.
        if own ~= other then return own > other end
        local function stationary(g)
            local chrome = g.hosts[g.current].chrome
            return chrome.x == anchor.frame.x and chrome.y == anchor.frame.y
        end
        if stationary(group) ~= stationary(peer) then return stationary(group) end
        return group.hookID < peer.hookID
    end

    local function absorb(group, peer, anchor)
        -- Tab handlers close over their original group. Rebuild them with
        -- the new row while keeping each plugin's standalone bounds intact.
        if not peer.grouped then releaseStandaloneInset(peer, peer.hosts[peer.current]) end
        for _, panel in ipairs(peer.members) do
            for _, tab in ipairs(peer.bindings[panel].tabs) do
                destroyTab(tab)
            end
        end
        local trailing = anchor.grouped and #anchor.backgrounds or 1
        for _, panel in ipairs(peer.members) do
            local binding = peer.bindings[panel]
            binding.group, binding.tabs, binding.beforeNative = group, {}, trailing
            group.members[#group.members + 1] = panel
            group.bindings[panel] = binding
        end
        peer.members, peer.bindings = {}, {}
        actions.finishGroup(peer)
    end

    local function matchesWithout(previous, current, skip)
        local index = 1
        for pos, bg in ipairs(current.backgrounds) do
            if pos ~= skip then
                if previous.backgrounds[index].icon ~= bg.icon then return false end
                index = index + 1
            end
        end
        return index == #previous.backgrounds + 1
    end

    local function insertedNativeIndex(previous, current)
        if not previous or not previous.grouped or not current.grouped then return nil end
        if #current.backgrounds ~= #previous.backgrounds + 1 then return nil end
        for pos, bg in ipairs(current.backgrounds) do
            if Host.spriteID(bg.component) == art.tabSelected and matchesWithout(previous, current, pos) then
                return pos
            end
        end
        for pos = 1, #current.backgrounds do
            if matchesWithout(previous, current, pos) then return pos end
        end
    end

    local function commitIncoming(group, previous, anchor, previewAfter)
        local inserted = insertedNativeIndex(previous, anchor)
        if not inserted then return end
        local peers = #previous.backgrounds
        for _, panel in ipairs(group.members) do
            local binding = group.bindings[panel]
            local before = math.min(binding.beforeNative or peers, peers)
            if previewAfter and previewAfter[panel] then
                binding.beforeNative = math.max(before + 1, inserted)
            else
                binding.beforeNative = math.min(before, inserted - 1)
            end
        end
    end

    local function hostsChanged(group, hosts)
        if #hosts ~= #group.hosts then return true end
        for index, host in ipairs(hosts) do
            if not matchingHost(group.hosts[index], host) then return true end
        end
        return false
    end

    -- A former frame identity anchors the group. Rectangles and matching tab
    -- art alone cannot confer ownership of an unrelated native window.
    local function reconcile(group)
        if not live(group) then error("native interface retired") end
        local preferred = group.hosts[group.current]
        local moving = movingHeader(group, preferred)
        if refreshResidents(group, preferred) then
            group.missingSince = nil
            return false
        end
        -- During a header move the client can replace a standalone window's
        -- hidden strip with an empty or provisional combined row. Keep its
        -- plugin tabs together until the native drop has actually settled.
        if moving then
            group.missingSince = nil
            return nil
        end
        local found = discover(group.area, group.previewBase or preferred)
        local previous = {}
        for _, host in ipairs(group.hosts) do
            previous[host.key] = host
        end
        local anchor, split = selectAnchor(group, found, preferred)
        if not anchor then
            -- A mode switch retires a standalone Metrics dock normally.
            if not group.grouped and Host.lightweightMetrics(preferred.spec, preferred.frame, preferred.scroll) then
                return nil, true
            end
            if waitingForAnchor(group, split) then return nil end
            return nil, true
        end
        group.missingSince = nil
        local previewBase, previewAfter = group.previewBase, group.previewAfter
        anchor = updatePreview(group, preferred, anchor, found)
        local hosts, peer = collectHosts(group, found, anchor)
        if not hosts then return nil end
        if peer then
            if not ownsMerge(group, peer, hosts, anchor) then return nil end
            absorb(group, peer, anchor)
        elseif previewBase and not anchor.previewIncoming then
            commitIncoming(group, previewBase, anchor, previewAfter)
        end
        local membershipChanged = reconcileMembership(group, found, anchor, hosts, preferred, split)
        if not peer and not hostsChanged(group, hosts) then
            for index, host in ipairs(hosts) do
                refreshHost(group, group.hosts[index], host)
            end
            return membershipChanged
        end

        local active = group.active
        local oldTabs, oldOverflows, nativeTabs = prepareRebuild(group, anchor, preferred)
        rebuildHosts(group, hosts, previous, preferred)
        rebuildTabs(group, hosts, oldTabs, nativeTabs)
        for _, view in ipairs(oldOverflows) do
            view:Destroy()
        end
        for _, oldHost in pairs(previous) do
            Components.destroy(oldHost.chrome, oldHost.chromeInterfaceID)
        end
        restoreActiveAfterRebuild(group, hosts, active)
        -- Native drop scripts may raise their frame after Logic. Present the new
        -- row's artwork and input together at the following Draw.
        group.paintPending = true
        return true
    end

    local function moveActive(group, current)
        restoreArtwork(group)
        for _, host in ipairs(group.hosts) do
            for _, flag in ipairs(host.flags) do
                restoreFlag(group, flag)
            end
        end
        local host = group.hosts[current]
        if group.grouped then borrow(group, host) end
        conceal(group, host)
        group.needsConceal = nil
    end

    local function reconcilePage(group, current)
        if not group.active then return false end
        local host, artwork = group.hosts[current], group.artwork
        if artwork and (artwork.host ~= host or artwork.component[artwork.field] ~= art.tabUnselected) then
            restoreArtwork(group)
        end
        if group.grouped and not group.artwork then borrow(group, host) end
        -- Preserve the active PrettyUI page when native scripts repaint its host.
        local changed = conceal(group, host)
        return changed or artwork ~= group.artwork
    end

    -- Restore the active page's artwork once after the native lock-state reflow.
    local function reconcileLock(group, current)
        if not group.lockTransition then return end
        if group.active then
            local host = group.hosts[current]
            if current ~= group.current then
                moveActive(group, current)
            else
                local saved = group.artwork
                if saved and (saved.host ~= host or saved.component[saved.field] ~= art.tabUnselected) then
                    restoreArtwork(group)
                end
                if group.grouped and not group.artwork then borrow(group, host) end
                conceal(group, host)
                group.needsConceal = nil
            end
        end
        group.lockTransition = nil
        return true
    end

    local function restoreRootInset(saved, oldWidth, oldHeight)
        local ownResize = false
        if oldWidth then
            local expected = saved.inset
            local width, height = expected[7], expected[8]
            expected[7], expected[8] = oldWidth, oldHeight
            ownResize = sameLayout(saved.component, expected)
            expected[7], expected[8] = width, height
        end
        if not ownResize and (not saved.baselineReset or not sameLayout(saved.component, saved.original)) then
            error("native script overwrote tab inset")
        end
        -- Allow one baseline reset after movement, lock or availability changes.
        -- Keep the allowance across idle ticks for deferred reflow.
        saved.baselineReset = nil
        applyLayout(saved.component, saved.inset)
        if not sameLayout(saved.component, saved.inset) then
            error("native reflow did not retain tab inset")
        end
    end

    local function reconcileRoots(group)
        local changed = false
        if not group.nativeRoots then return changed end
        for _, saved in ipairs(group.nativeRoots) do
            if saved.changed then
                local oldWidth, oldHeight = Host.fitInset(saved)
                local matches = sameLayout(saved.component, saved.inset)
                if matches == nil then error("native content layout retired") end
                if not matches then
                    restoreRootInset(saved, oldWidth, oldHeight)
                    changed = true
                end
                if saved.component.width < 0 or saved.component.height < 0 then
                    error("native content root resized below its bounds")
                end
            end
        end
        return changed
    end

    local function nativeChildrenChanged(host, tabs)
        local changed, count = false, 0
        tabs:IterateDynamicComponents(function(child)
            if not same(child.parent, tabs) then return false end
            count = count + 1
            local saved = host.nativeLayout[count]
            if
                not saved
                or saved.component ~= child
                or child.x ~= saved.x + saved.offset
                or child.y ~= saved.y
                or child.width ~= saved.width
                or child.height ~= saved.height
                or saved.tabIcon and spriteID(child) ~= saved.tabIcon
            then
                changed = true
                return true
            end
            return false
        end)
        return changed or count ~= #host.children
    end

    -- Native scripts can repaint rows after Logic, reusing components with new
    -- icons. Detect those changes before Draw updates artwork and input positions.
    local function nativeRowChanged(group, quick)
        -- Either resident can repaint its native-only coordinates before the
        -- outgoing selection disappears. Reapply the same order to both.
        if group.selectionHandoff then return true end
        local selected = selectedFrame(group)
        if selected ~= group.current then return true end
        local host = group.hosts[selected]
        if not host then return false end
        local tabs = ui.Interfaces:GetComponent(host.spec.TABS)
        if not tabs or tabs.visible ~= host.grouped then return true end
        if not host.grouped then
            -- Draw can translate the chrome before the next Logic tick. Check
            -- the guide against its original position while we still have it.
            if not quick and (host.frame.x ~= host.chrome.x or host.frame.y ~= host.chrome.y) then
                movingHeader(group, host)
            end
            return false
        end
        if
            group.incomingPreview
            and host.key == group.incomingPreview
            and (host.frame.x ~= host.previewTargetX or host.frame.y ~= host.previewTargetY)
        then
            return true
        end
        if
            host.overflow
            and (
                tabs.x ~= host.overflow.x
                or tabs.y ~= host.overflow.y
                or tabs.width ~= host.overflow.width
                or tabs.scrollX ~= host.overflow.scrollX
                or host.content.width ~= host.overflow.bandWidth
            )
        then
            return true
        end
        if quick then return nativeChildrenChanged(host, tabs) end
        if Divider.changed(host) then return true end
        if not group.incomingPreview and Host.incomingPreview(group, host) then return true end
        return nativeChildrenChanged(host, tabs)
    end

    local function releaseGroup(group)
        local failed
        local function attempt(callback)
            local ok, problem = pcall(callback)
            if not ok then failed = failed or problem end
        end
        attempt(function()
            stopSortInputs(group)
            group.nativeSort = nil
        end)
        if group.constructingTab then
            attempt(function()
                destroyTab(group.constructingTab)
                group.constructingTab = nil
            end)
        end
        attempt(function() nativePage(group) end)
        attempt(function() releaseObservers(group) end)
        for _, host in ipairs(group.hosts) do
            if host.grouped then
                attempt(function() Divider.restore(host) end)
                attempt(function() TabLayout.restore(host.tabs) end)
            end
        end
        if group.nativeRoots then
            for _, saved in ipairs(group.nativeRoots) do
                if saved.changed then
                    attempt(function()
                        if
                            live(group)
                            and identity(saved.component) == saved.key
                            and ui.Interfaces:GetInterface(saved.owner) ~= nil
                        then
                            applyLayout(saved.component, saved.original)
                            Components.setHidden(saved.component, saved.hidden)
                        end
                        saved.changed = false
                    end)
                end
            end
        end
        for _, host in ipairs(group.hosts) do
            attempt(function() NativeHeader.destroy(Host, group, host) end)
            if host.nativeTab then
                attempt(function()
                    destroyTab(host.nativeTab)
                    host.nativeTab = nil
                end)
            end
            if host.seam then
                attempt(function()
                    Components.destroy(host.seam, host.owner)
                    host.seam = nil
                end)
            end
            if host.overflow then
                attempt(function()
                    host.overflow:Destroy()
                    host.overflow = nil
                end)
            end
            for _, key in ipairs({ "tabBuffer", "seam", "divider", "chrome" }) do
                local owned = host[key]
                if owned then
                    attempt(function()
                        Components.destroy(owned, key == "seam" and host.owner or host.chromeInterfaceID)
                        host[key] = nil
                    end)
                end
            end
        end
        if failed then
            group.failure = failed
            warn(failed)
            return false
        end
        return true
    end

    return {
        createHost = createHost,
        reconcile = reconcile,
        moveActive = moveActive,
        reconcilePage = reconcilePage,
        reconcileLock = reconcileLock,
        reconcileRoots = reconcileRoots,
        nativeRowChanged = nativeRowChanged,
        releaseGroup = releaseGroup,
    }
end

return NativeReconcile
