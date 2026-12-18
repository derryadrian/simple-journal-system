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

// Editor teks sederhana (toolbar B/I/U, daftar, tautan) untuk isian bertanda
// `.enr-richtext[data-target]`. Isinya disalin ke input tersembunyi saat form dikirim.
function handleToolbarClick(event) {
  const button = event.target.closest(".enr-toolbar-btn[data-cmd]")
  if (!button) return false

  event.preventDefault()
  const wrapper = button.closest(".enr-richtext-wrapper")
  const editor = wrapper && wrapper.querySelector(".enr-richtext")
  if (!editor) return true

  editor.focus()
  const command = button.getAttribute("data-cmd")

  if (command === "createLink") {
    const url = window.prompt("Link URL (https://...)")
    if (url) document.execCommand("createLink", false, url)
  } else {
    document.execCommand(command, false, null)
  }

  return true
}

function syncRichText(event) {
  event.target.querySelectorAll(".enr-richtext[data-target]").forEach((editor) => {
    const input = document.getElementById(editor.getAttribute("data-target"))
    if (input) input.value = editor.innerHTML
  })
}

// Kotak unggah gambar: tombol "Upload File", klik area, dan seret-lepas.
function showPickedFile(input) {
  const label = document.querySelector(`[data-file-name="${input.id}"]`)
  if (label) label.textContent = input.files && input.files[0] ? input.files[0].name : ""
}

function handleFilePick(event) {
  const trigger = event.target.closest("[data-file-pick], .ojs-dropzone[data-file-input]")
  if (!trigger) return false

  const id = trigger.getAttribute("data-file-pick") || trigger.getAttribute("data-file-input")
  const input = document.getElementById(id)
  if (!input) return false

  event.preventDefault()
  input.click()
  return true
}

function handleDrop(event) {
  const zone = event.target.closest(".ojs-dropzone[data-file-input]")
  if (!zone) return

  event.preventDefault()
  if (event.type !== "drop") return

  const input = document.getElementById(zone.getAttribute("data-file-input"))
  if (input && event.dataTransfer && event.dataTransfer.files.length > 0) {
    input.files = event.dataTransfer.files
    showPickedFile(input)
  }
}

// Panel detail review (drawer): dibuka lewat data-rvd-open, ditutup lewat data-rvd-close.
function openReviewDrawer(id) {
  const overlay = document.getElementById(id)
  if (!overlay) return

  document.body.style.overflow = "hidden"
  overlay.classList.add("rvd-open")
  overlay.setAttribute("aria-hidden", "false")
}

function closeReviewDrawer(overlay) {
  overlay.classList.remove("rvd-open")
  overlay.setAttribute("aria-hidden", "true")

  if (!document.querySelector(".rvd-overlay.rvd-open")) {
    document.body.style.overflow = ""
  }
}

function handleReviewDrawerClick(event) {
  const opener = event.target.closest("[data-rvd-open]")

  if (opener) {
    event.preventDefault()
    openReviewDrawer(opener.getAttribute("data-rvd-open"))
    return true
  }

  const closer = event.target.closest("[data-rvd-close]")
  const backdrop = event.target.classList && event.target.classList.contains("rvd-overlay")
  const overlay = closer ? closer.closest(".rvd-overlay") : backdrop ? event.target : null

  if (overlay) {
    event.preventDefault()
    closeReviewDrawer(overlay)
    return true
  }

  return false
}

function handleEscape(event) {
  if (event.key !== "Escape") return
  document.querySelectorAll(".rvd-overlay.rvd-open").forEach(closeReviewDrawer)
}


export function initOjsUi() {
    document.addEventListener("click", (event) => {
    if (handleReviewDrawerClick(event)) return
    if (handleToolbarClick(event)) return
    handleFilePick(event)
  })
  document.addEventListener("keydown", handleEscape)
  document.addEventListener("submit", syncRichText, true)
  document.addEventListener("dragover", handleDrop)
  document.addEventListener("drop", handleDrop)
  document.addEventListener("change", (event) => {
    if (event.target.matches("input[type=file][id^='issue-cover-input-']")) {
      showPickedFile(event.target)
    }
  })

  document.addEventListener("click", handleClick)
  scheduleFlashDismissal()
}
