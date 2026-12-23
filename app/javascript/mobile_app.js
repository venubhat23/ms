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

  function onPageLoad() {
    wrapTables()
    stackTables()
    showInstallBar()
  }

  document.addEventListener("DOMContentLoaded", onPageLoad)
  document.addEventListener("turbo:load", onPageLoad)
  document.addEventListener("turbo:frame-load", function () { wrapTables(); stackTables() })
  if (document.readyState !== "loading") onPageLoad()
})()
