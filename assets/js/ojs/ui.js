// Framework-free UI behavior for pages ported from the anjay OJS theme.

function closeAllDropdowns() {
  document.querySelectorAll(".dropdown.open").forEach((element) => {
    element.classList.remove("open")
  })

  document.querySelectorAll(".dropdown-menu.show, .user-dropdown-menu.show").forEach((element) => {
    element.classList.remove("show")
  })

  document.querySelectorAll("[data-ojs-toggle].active").forEach((element) => {
    element.classList.remove("active")
  })
}

function resolveMenu(toggle) {
  const selector = toggle.getAttribute("data-ojs-toggle")
  const container = toggle.closest(".dropdown, .user-dropdown")

  if (selector) {
    const scoped = container && container.querySelector(selector)
    return scoped || document.querySelector(selector)
  }

  return container && container.querySelector(".dropdown-menu, .user-dropdown-menu")
}

function toggleDropdown(toggle) {
  const menu = resolveMenu(toggle)
  const container = toggle.closest(".dropdown, .user-dropdown")

  const isOpen =
    (container && container.classList.contains("open")) ||
    (menu && menu.classList.contains("show"))

  closeAllDropdowns()

  if (isOpen) return

  if (container && container.classList.contains("dropdown")) {
    container.classList.add("open")
  }

  if (menu) {
    menu.classList.add("show")
  }

  toggle.classList.add("active")
}

// Lipat/buka menu sidebar dashboard (header bertanda data-ojs-collapse).
function toggleSection(header) {
  const menu = header.nextElementSibling
  const arrow = header.querySelector(".sidebar-arrow")
  if (!menu) return

  const hidden = menu.style.display === "none"
  menu.style.display = hidden ? "block" : "none"
  if (arrow) arrow.style.transform = hidden ? "rotate(0deg)" : "rotate(-90deg)"
}

function handleClick(event) {
  const header = event.target.closest("[data-ojs-collapse]")

  if (header) {
    event.preventDefault()
    toggleSection(header)
    return
  }

  const toggle = event.target.closest("[data-ojs-toggle]")

  if (toggle) {
    event.preventDefault()
    toggleDropdown(toggle)
    return
  }

  if (!event.target.closest(".dropdown, .user-dropdown")) {
    closeAllDropdowns()
  }
}

function scheduleFlashDismissal() {
  const dismiss = () => {
    document.querySelectorAll(".flash-message").forEach((message) => {
      setTimeout(() => {
        message.classList.add("fade-out")
        setTimeout(() => message.remove(), 300)
      }, 1500)
    })
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", dismiss, {once: true})
  } else {
    dismiss()
  }
}

export function initOjsUi() {
  document.addEventListener("click", handleClick)
  scheduleFlashDismissal()
}
