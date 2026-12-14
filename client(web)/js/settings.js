function validHandle(handle) {
  return /^[A-Za-z0-9_.-]{1,64}$/.test(handle)
}
function sessionDetails() {
  const { name, email } = state.session.user
  return `<section><h3>${esc(name)}</h3><small>${esc(email)}</small>
 <button data-action="logout">${icon('logout')} Sign out</button>
 <small>Signing out clears cached reports. Handles and preferences stay on this device.</small>
 <button data-action="logout-clear" class="quiet">Sign out and clear this device</button></section>`
}
function manageHandles() {
  if (!state.session) return ''
  return `<section><h3>Connected handles</h3><form id="handles" class="stack">
 ${state.data.order
   .map(
     (
       id,
       index,
     ) => `<div class="stack"><div class="between"><span class="row">${badge(id)}${platforms[id].name}</span><div class="row">
 ${index ? iconButton('move', 'keyboard_arrow_up', 'Move ' + id + ' up', id + ':-1') : ''}
 ${index < 3 ? iconButton('move', 'keyboard_arrow_down', 'Move ' + id + ' down', id + ':1') : ''}
 ${iconButton('remove', 'delete_outline', 'Clear ' + id, id)}</div></div>
 <input aria-label="${platforms[id].name} handle" name="${id}" maxlength="64" placeholder="Enter handle" value="${esc(state.data.handles[id])}"></div>`,
   )
   .join('')}
 <small role="alert"></small><button class="primary" type="submit">Save handles</button></form></section>`
}
function settings() {
  openSheet(
    'Settings',
    `${sessionDetails()}
 <section><div class="between"><h3>Appearance</h3><button data-action="theme" class="small">${icon(config.theme === 'dark' ? 'light_mode' : 'dark_mode')} Switch to ${config.theme === 'dark' ? 'light' : 'dark'}</button></div>
 <small>Accent · ${accents[config.accent][0]}</small><div class="between">${Object.entries(accents)
   .map(
     ([key, palette]) =>
       `<button class="swatch" data-action="accent" data-value="${key}" aria-pressed="${config.accent === key}" title="${palette[0]}" aria-label="${palette[0]}" style="--color:${palette[config.theme === 'dark' ? 2 : 1]}"></button>`,
   )
   .join('')}</div></section>
 ${manageHandles()}
 <section>${state.session ? '<button data-action="clear">Clear cached reports</button>' : ''}<button class="bad" data-action="reset">Clear my local data</button></section>`,
    'drawer',
  )
  const handles = document.getElementById('handles')
  if (handles) handles.onsubmit = saveHandles
}
function setAccent(key) {
  config.accent = key
  applyTheme()
  render()
  settings()
}
function moveHandle(value) {
  const [id, direction] = value.split(':')
  const container = document.getElementById('handles')
  const item = container.querySelector('[name="' + id + '"]').parentElement
  if (direction === '-1') item.previousElementSibling.before(item)
  else item.nextElementSibling.after(item)
  // Preserve unsaved inputs while rebuilding the order controls.
  const drafts = new FormData(container)
  state.data.order = [...drafts.keys()]
  saveState()
  render()
  const top = sheet.scrollTop
  settings()
  for (const [name, value] of drafts) document.querySelector('[name="' + name + '"]').value = value
  sheet.scrollTop = top
}
function removeHandle(id) {
  const input = document.getElementById('handles').elements[id]
  input.value = ''
  input.focus()
}
function saveHandles(e) {
  e.preventDefault()
  const form = e.currentTarget
  const next = {}
  for (const [id, raw] of new FormData(form)) {
    const handle = raw.trim()
    if (!handle) continue
    if (!validHandle(handle)) {
      form.querySelector('[role=alert]').textContent = 'Check the ' + platforms[id].name + ' handle.'
      return
    }
    next[id] = handle
  }
  for (const id of platformIds) {
    if (next[id] !== state.data.handles[id]) {
      delete state.profiles[id]
      delete state.activity[id]
    }
    state.data.rivals[id] = state.data.rivals[id].filter(
      (r) => r.toLowerCase() !== next[id]?.toLowerCase(),
    )
  }
  delete state.data.snapshot
  state.data.handles = next
  if (!next[state.selected]) state.selected = state.data.order.find((id) => next[id]) || 'codeforces'
  resetCoach(
    next[state.coach.platform] ? state.coach.platform : coachIds.find((id) => next[id]) || 'codeforces',
  )
  saveState()
  closeSheet()
  syncAll()
  if (state.view === 'Analysis') loadHistory()
}
function clearReports() {
  state.data.reports = {}
  clearReview()
  saveState()
  closeSheet()
  render()
  toast('Cached reports cleared')
}
function resetApp() {
  if (!confirm('Clear this account’s handles, reminders and reports from this browser?')) return
  save(accountKey(), null)
  closeSheet()
  loadAccount()
  syncAll()
}
