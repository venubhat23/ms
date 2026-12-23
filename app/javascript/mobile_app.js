// Loaded as a classic script (not through the importmap) so it also runs on
// the standalone pages that have no importmap: logins, themes, checkout.
(function () {
  var PHONE_WIDTH = 768
  var TABLET_WIDTH = 992
  var DISMISS_KEY = "ms-install-dismissed"
  var installPrompt = null

  if ("serviceWorker" in navigator) {
    window.addEventListener("load", function () {
      navigator.serviceWorker.register("/service-worker").catch(function () {})
    })
  }

  // Older browsers. Safari before 16.4 can't read the importmap that loads the
  // menu search and table sorting, so it gets the standard shim for it.
  var supportsImportMaps = window.HTMLScriptElement && HTMLScriptElement.supports && HTMLScriptElement.supports("importmap")
  if (!supportsImportMaps && document.querySelector('script[type="importmap"]')) {
    var shim = document.createElement("script")
    shim.src = "https://cdn.jsdelivr.net/npm/es-module-shims@1.10.0/dist/es-module-shims.js"
    document.head.appendChild(shim)
  }

  if (!Element.prototype.replaceChildren) {
    var replaceChildren = function () {
      while (this.firstChild) this.removeChild(this.firstChild)
      this.append.apply(this, arguments)
    }
    Element.prototype.replaceChildren = replaceChildren
    DocumentFragment.prototype.replaceChildren = replaceChildren
  }

  if (!String.prototype.replaceAll) {
    String.prototype.replaceAll = function (find, value) {
      return find instanceof RegExp ? this.replace(find, value) : this.split(find).join(value)
    }
  }

  // "Copy" buttons: missing in older and in-app browsers.
  if (!navigator.clipboard) {
    try {
      Object.defineProperty(navigator, "clipboard", {
        configurable: true,
        value: {
          writeText: function (text) {
            var box = document.createElement("textarea")
            box.value = text
            box.setAttribute("readonly", "")
            box.style.cssText = "position:fixed;top:0;left:0;opacity:0"
            document.body.appendChild(box)
            box.select()
            box.setSelectionRange(0, box.value.length)
            var copied = false
            try { copied = document.execCommand("copy") } catch (e) {}
            box.remove()
            return copied ? Promise.resolve() : Promise.reject(new Error("Copy is not supported"))
          }
        }
      })
    } catch (e) {}
  }

  function installDismissed() {
    try { return localStorage.getItem(DISMISS_KEY) === "1" } catch (e) { return false }
  }

  function dismissInstall() {
    try { localStorage.setItem(DISMISS_KEY, "1") } catch (e) {}
    var bar = document.getElementById("ms-install-bar")
    if (bar) bar.remove()
  }

  function isStandalone() {
    return window.matchMedia("(display-mode: standalone)").matches || window.navigator.standalone === true
  }

  function isIos() {
    return /iphone|ipad|ipod/i.test(window.navigator.userAgent)
  }

  function showInstallBar() {
    if (window.innerWidth > PHONE_WIDTH || isStandalone() || installDismissed()) return
    if (!installPrompt && !isIos()) return
    if (document.getElementById("ms-install-bar")) return

    var bar = document.createElement("div")
    bar.id = "ms-install-bar"
    bar.innerHTML = installPrompt
      ? '<span>Install the Marali Santhe app</span><button type="button" data-install>Install</button><button type="button" data-dismiss aria-label="Close">&times;</button>'
      : '<span>Tap Share, then Add to Home Screen to install the app</span><button type="button" data-dismiss aria-label="Close">&times;</button>'
    document.body.appendChild(bar)
  }

  window.addEventListener("beforeinstallprompt", function (event) {
    event.preventDefault()
    installPrompt = event
    showInstallBar()
  })

  window.addEventListener("appinstalled", dismissInstall)

  document.addEventListener("click", function (event) {
    if (event.target.closest("#ms-install-bar [data-dismiss]")) {
      dismissInstall()
    } else if (event.target.closest("#ms-install-bar [data-install]") && installPrompt) {
      installPrompt.prompt()
      installPrompt.userChoice.then(function () { installPrompt = null; dismissInstall() })
    }
  })

  // Any table not already inside a scroller gets one, so a wide table scrolls
  // inside itself instead of pushing the whole page sideways.
  function wrapTables() {
    if (window.innerWidth > TABLET_WIDTH) return

    document.querySelectorAll("table").forEach(function (table) {
      if (table.parentElement.closest("table, .table-responsive, .ms-table-scroll")) return

      var wrapper = document.createElement("div")
      wrapper.className = "ms-table-scroll"
      table.parentNode.insertBefore(wrapper, table)
      wrapper.appendChild(table)
    })
  }

  // Data tables become one card per row, each cell labelled with its column
  // heading, so the whole row is readable without swiping sideways. Tables
  // people type into stay as tables: their columns only make sense lined up.
  function stackTables() {
    if (window.innerWidth > PHONE_WIDTH) return

    document.querySelectorAll(".main-content table").forEach(function (table) {
      if (table.classList.contains("ms-stack-table") || table.closest("td")) return

      var headings = Array.prototype.map.call(table.querySelectorAll("thead th"), function (th) {
        return th.textContent.trim().replace(/\s+/g, " ")
      })
      if (headings.length < 2) return
      if (table.querySelector("tbody input:not([type='checkbox']):not([type='hidden']), tbody select, tbody textarea")) return

      table.classList.add("ms-stack-table")
      table.querySelectorAll("tbody tr").forEach(function (row) {
        Array.prototype.forEach.call(row.children, function (cell, index) {
          if (cell.colSpan > 1) cell.classList.add("ms-stack-full")
          else cell.setAttribute("data-label", headings[index] || "")
        })
      })
      // Totals: "Total" often spans several columns, so count columns, not cells.
      table.querySelectorAll("tfoot tr").forEach(function (row) {
        var column = 0
        Array.prototype.forEach.call(row.children, function (cell) {
          if (cell.colSpan > 1) cell.classList.add("ms-stack-full")
          else cell.setAttribute("data-label", headings[column] || "")
          column += cell.colSpan
        })
      })
    })
  }

  // The customer layout wires its own drawer and uses a different sidebar id.
  function setDrawer(open) {
    var sidebar = document.getElementById("sidebar")
    if (!sidebar) return

    sidebar.classList.toggle("show", open)
    var backdrop = document.getElementById("ms-drawer-backdrop")
    if (open && !backdrop) {
      backdrop = document.createElement("div")
      backdrop.id = "ms-drawer-backdrop"
      document.body.appendChild(backdrop)
    } else if (!open && backdrop) {
      backdrop.remove()
    }
  }

  document.addEventListener("click", function (event) {
    if (event.target.closest('.mobile-toggle[data-bs-toggle="sidebar"]')) {
      var sidebar = document.getElementById("sidebar")
      if (sidebar) setDrawer(!sidebar.classList.contains("show"))
    } else if (event.target.id === "ms-drawer-backdrop" || event.target.closest("#sidebar a[href]:not([data-bs-toggle])")) {
      setDrawer(false)
    }
  })

  // Turning a tablet sideways brings the normal menu back.
  window.addEventListener("resize", function () {
    if (window.innerWidth > TABLET_WIDTH) setDrawer(false)
  })

  // Close before Turbo snapshots the page so Back doesn't restore an open drawer.
  document.addEventListener("turbo:before-cache", function () { setDrawer(false) })

  // Dropdown menus (the "..." row actions) are cut off by the overflow:hidden
  // that layout_fix.css forces on tables, cards and containers. While open, the
  // menu moves to <body>, where nothing can clip it, and goes back on close.
  var openMenu = null

  function placeMenu() {
    if (!openMenu) return

    var gap = 4
    var edge = 8
    var menu = openMenu.menu
    var button = openMenu.toggle.getBoundingClientRect()
    var viewWidth = document.documentElement.clientWidth
    var viewHeight = window.innerHeight
    var below = viewHeight - button.bottom - gap - edge
    var above = button.top - gap - edge

    menu.style.maxHeight = "none"
    var needed = menu.offsetHeight
    var goUp = needed > below && above > below
    var height = Math.min(needed, Math.max(goUp ? above : below, 80))
    menu.style.maxHeight = height + "px"

    var top = goUp ? button.top - gap - height : button.bottom + gap
    var width = menu.offsetWidth
    // Line up with whichever side of the button has room for the menu.
    var left = button.left + width + edge <= viewWidth && !menu.classList.contains("dropdown-menu-end")
      ? button.left
      : button.right - width
    left = Math.max(edge, Math.min(left, viewWidth - width - edge))
    top = Math.max(edge, Math.min(top, viewHeight - height - edge))

    menu.style.setProperty("--ms-menu-top", top + "px")
    menu.style.setProperty("--ms-menu-left", left + "px")
  }

  function returnMenu() {
    if (!openMenu) return

    var menu = openMenu.menu
    var marker = openMenu.marker
    openMenu = null
    menu.classList.remove("ms-floating-menu")
    menu.style.removeProperty("max-height")
    menu.style.removeProperty("--ms-menu-top")
    menu.style.removeProperty("--ms-menu-left")
    // The row can be gone by now if the page redrew the table.
    if (marker.isConnected) marker.parentNode.replaceChild(menu, marker)
    else menu.remove()
  }

  document.addEventListener("show.bs.dropdown", function (event) {
    var toggle = event.target
    if (event.defaultPrevented || !toggle.closest || !toggle.closest(".main-content")) return
    var menu = toggle.parentNode.querySelector(".dropdown-menu")
    if (!menu) return

    returnMenu()
    var marker = document.createComment("dropdown menu")
    menu.parentNode.replaceChild(marker, menu)
    menu.classList.add("ms-floating-menu")
    document.body.appendChild(menu)
    openMenu = { toggle: toggle, menu: menu, marker: marker }
  })

  document.addEventListener("shown.bs.dropdown", placeMenu)
  document.addEventListener("hidden.bs.dropdown", function (event) {
    if (openMenu && openMenu.toggle === event.target) returnMenu()
  })
  window.addEventListener("resize", placeMenu)
  window.addEventListener("scroll", function (event) {
    if (openMenu && event.target !== openMenu.menu) placeMenu()
  }, true)

  // Bootstrap finds a menu's button by its place in the page, so its keyboard
  // support has to be repeated here while the menu sits in <body>.
  window.addEventListener("keydown", function (event) {
    if (!openMenu) return

    var toggle = openMenu.toggle
    var inMenu = openMenu.menu.contains(event.target)
    if (!inMenu && !(event.key === "Tab" && !event.shiftKey && toggle.contains(event.target))) return
    if (["Tab", "Escape", "ArrowDown", "ArrowUp"].indexOf(event.key) === -1) return

    var items = Array.prototype.slice.call(openMenu.menu.querySelectorAll(".dropdown-item:not(.disabled):not(:disabled)"))
    var back = event.key === "ArrowUp" || (event.key === "Tab" && event.shiftKey)
    var next = items[items.indexOf(document.activeElement) + (back ? -1 : 1)]

    event.stopImmediatePropagation()
    if (event.key === "Escape" || (event.key === "Tab" && !next)) {
      if (event.key === "Escape") event.preventDefault()
      window.bootstrap.Dropdown.getOrCreateInstance(toggle).hide()
      toggle.focus()
      return
    }
    event.preventDefault()
    if (next) next.focus()
  }, true)

  document.addEventListener("turbo:before-cache", function () {
    if (openMenu) window.bootstrap.Dropdown.getOrCreateInstance(openMenu.toggle).hide()
  })

  // Lists that arrive whole get page buttons here: data-ms-pager="10" goes on
  // the element whose children are the records. Only the display is paged, so
  // the page's own search, sorting, totals, tick boxes and printing keep
  // working on every record.
  //   data-ms-pager-key="data-x"  neighbours with the same data-x count as one
  //   data-ms-pager-head          on a child: a heading for the records below it
  function pageButton(label, page, options) {
    var item = document.createElement("li")
    item.className = "page-item" + (options.active ? " active" : "") + (options.disabled ? " disabled" : "")
    var button = document.createElement("button")
    button.type = "button"
    button.className = "page-link"
    button.textContent = label
    if (options.active) button.setAttribute("aria-current", "page")
    if (options.disabled) button.disabled = true
    else button.setAttribute("data-page", page)
    item.appendChild(button)
    return item
  }

  function setUpPager(list, index) {
    if (list.msPager) return
    list.msPager = true

    var size = parseInt(list.getAttribute("data-ms-pager"), 10) || 10
    var keyName = list.getAttribute("data-ms-pager-key")
    var stateKey = "msPager" + index
    var page = (window.history.state && window.history.state[stateKey]) || 1
    var pages = 1
    var lastCount = null
    var bar = document.createElement("div")
    bar.className = "ms-pager"
    bar.hidden = true
    var anchor = list.tagName === "TBODY" ? list.closest(".table-responsive, .psum-scroll, .ms-table-scroll") || list.closest("table") : list
    anchor.parentNode.insertBefore(bar, anchor.nextSibling)

    function isFilteredOut(row) {
      return row.hidden || row.style.display === "none"
    }

    function draw() {
      var records = []
      var heads = []
      Array.prototype.forEach.call(list.children, function (row) {
        if (row.hasAttribute("data-ms-pager-head")) {
          heads.push({ row: row, first: records.length })
          return
        }
        if (isFilteredOut(row)) { row.classList.remove("ms-page-off"); return }
        var key = keyName && row.getAttribute(keyName)
        var last = records[records.length - 1]
        if (key && last && last.key === key) last.rows.push(row)
        else records.push({ key: key, rows: [row] })
      })

      // A new search or sort order starts at its first page.
      if (lastCount !== null && (filterChanged ? lastCount !== records.length : reordered && lastCount === records.length)) page = 1
      filterChanged = reordered = false
      lastCount = records.length
      pages = Math.max(1, Math.ceil(records.length / size))
      page = Math.min(Math.max(1, page), pages)

      var start = (page - 1) * size
      var end = Math.min(start + size, records.length)
      records.forEach(function (record, i) {
        record.rows.forEach(function (row) { row.classList.toggle("ms-page-off", i < start || i >= end) })
      })
      heads.forEach(function (head, i) {
        var next = i + 1 < heads.length ? heads[i + 1].first : records.length
        head.row.classList.toggle("ms-page-off", next <= start || head.first >= end)
      })

      bar.hidden = pages === 1
      if (pages === 1) return
      bar.replaceChildren()
      var info = document.createElement("div")
      info.className = "ms-pager-info"
      info.textContent = "Showing " + (start + 1) + "–" + end + " of " + records.length
      var links = document.createElement("ul")
      links.className = "pagination mb-0"
      links.appendChild(pageButton("‹ Prev", page - 1, { disabled: page === 1 }))
      for (var n = 1; n <= pages; n++) {
        if (n === 1 || n === pages || Math.abs(n - page) <= 2) links.appendChild(pageButton(String(n), n, { active: n === page }))
        else if (Math.abs(n - page) === 3) links.appendChild(pageButton("…", 0, { disabled: true }))
      }
      links.appendChild(pageButton("Next ›", page + 1, { disabled: page === pages }))
      bar.append(info, links)
    }

    bar.addEventListener("click", function (event) {
      var button = event.target.closest("[data-page]")
      if (!button) return
      page = parseInt(button.getAttribute("data-page"), 10)
      // Kept with the page so a reload or Back returns to the same place.
      try {
        var state = Object.assign({}, window.history.state)
        state[stateKey] = page
        window.history.replaceState(state, "")
      } catch (e) {}
      draw()
      if (anchor.getBoundingClientRect().top < 0) anchor.scrollIntoView({ block: "start" })
    })

    var filterChanged = false
    var reordered = false
    draw()
    new MutationObserver(function (changes) {
      var relevant = false
      changes.forEach(function (change) {
        if (change.type === "childList" && change.target === list) relevant = reordered = true
        if (change.type === "attributes" && change.target.parentNode === list) relevant = filterChanged = true
      })
      if (relevant) draw()
    }).observe(list, { childList: true, subtree: true, attributes: true, attributeFilter: ["style", "hidden"] })
  }

  function setUpPagers() {
    Array.prototype.forEach.call(document.querySelectorAll("[data-ms-pager]"), setUpPager)
  }

  // Search boxes that filter the rows on screen: once a list has more pages,
  // Enter searches all of them.
  function setUpSearchAll() {
    Array.prototype.forEach.call(document.querySelectorAll("input[data-ms-search-all]"), function (input) {
      if (input.msSearchAll) return
      input.msSearchAll = true

      var url = new URL(window.location.href)
      var searched = url.searchParams.get("search")
      if (!searched && !document.querySelector(".main-content .pagination")) return
      if (searched && !input.value) input.value = searched
      input.placeholder = "Type, then Enter to search all pages"
      input.title = input.placeholder
      input.addEventListener("keydown", function (event) {
        if (event.key !== "Enter") return
        event.preventDefault()
        url.searchParams.delete("page")
        if (input.value.trim()) url.searchParams.set("search", input.value.trim())
        else url.searchParams.delete("search")
        window.location.href = url.toString()
      })
    })
  }

  function onPageLoad() {
    setUpPagers()
    setUpSearchAll()
    wrapTables()
    stackTables()
    showInstallBar()
  }

  document.addEventListener("DOMContentLoaded", onPageLoad)
  document.addEventListener("turbo:load", onPageLoad)
  document.addEventListener("turbo:frame-load", function () { wrapTables(); stackTables() })
  if (document.readyState !== "loading") onPageLoad()
})()
