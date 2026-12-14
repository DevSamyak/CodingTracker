function countdown(ms) {
  const seconds = Math.max(0, Math.floor(ms / 1000))
  return [Math.floor(seconds / 3600), Math.floor(seconds / 60) % 60, seconds % 60]
    .map((v, i) => String(v).padStart(2, '0') + 'hms'[i])
    .join(' ')
}
function filterContests(value) {
  state.filter = value
  render()
}
function contestGroup(c) {
  if (Date.parse(c.endTime) <= Date.now()) return ''
  if (Date.parse(c.startTime) <= Date.now()) return 'Live now'
  const start = dayKey(0, c.startTime)
  if (start === dayKey()) return 'Today'
  if (start === dayKey(1)) return 'Tomorrow'
  return start <= dayKey(7) ? 'This week' : 'Later'
}
function contests() {
  const rows = state.contests
    .filter(
      (c) =>
        platformIds.includes(c.platformId) && (state.filter === 'all' || c.platformId === state.filter),
    )
    .sort((a, b) => Date.parse(a.startTime) - Date.parse(b.startTime))
  const groups = ['Live now', 'Today', 'Tomorrow', 'This week', 'Later']
  const timeline = groups
    .map((group) => {
      const list = rows.filter((c) => contestGroup(c) === group)
      return list.length
        ? `<section class="panel reveal"><h2>${group}</h2><div class="list">${list.map(contestRow).join('')}</div></section>`
        : ''
    })
    .join('')
  return (
    tabs(['all', ...platformIds], state.filter, 'filter') +
    (state.busy && !timeline
      ? skeleton(320)
      : timeline ||
        '<div class="panel between"><p>No upcoming contests for this filter.</p><button data-action="sync">Refresh</button></div>')
  )
}
function contestRow(c) {
  const index = state.contests.indexOf(c)
  const live = contestGroup(c) === 'Live now',
    reminded = state.data.reminders[c.id]
  return `<article class="item"><div><div class="row">${badge(c.platformId)}<h3>${esc(c.name)}</h3></div>
 <p>${platforms[c.platformId].name} · ${new Date(c.startTime).toLocaleString([], { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' })} · ${Math.round(c.durationSeconds / 60)} min ${c.isRated ? '<span class="pill">Rated</span>' : ''}</p></div>
 <div class="actions"><span class="mono countdown ${live ? 'live good' : ''}" data-clock="${index}" data-group="${contestGroup(c)}">${live ? '<i class="dot"></i> LIVE NOW' : 'Starts in ' + countdown(Date.parse(c.startTime) - Date.now())}</span>
 ${iconButton('remind', reminded ? 'notifications_active' : 'notifications_none', reminded ? 'Remove reminder' : 'Remind me', index)}
 ${iconButton('calendar', 'event', 'Download calendar file', index)}
 ${link(c.url, 'Open')}</div></article>`
}
function updateContests() {
  for (const node of document.querySelectorAll('[data-clock]')) {
    const c = state.contests[node.dataset.clock]
    if (!c || contestGroup(c) !== node.dataset.group) {
      render()
      break
    }
    if (node.dataset.group !== 'Live now')
      node.textContent = 'Starts in ' + countdown(Date.parse(c.startTime) - Date.now())
  }
  for (const c of state.contests) {
    const remaining = Date.parse(c.startTime) - Date.now()
    if (state.data.reminders[c.id] !== true || remaining > 900000 || remaining < 0) continue
    const text = c.name + ' starts in ' + Math.ceil(remaining / 60000) + ' min'
    state.data.reminders[c.id] = 'sent'
    saveState()
    toast(text)
    if (window.Notification?.permission === 'granted')
      try {
        new Notification(text)
      } catch {}
  }
}
function toggleReminder(index) {
  const c = state.contests[index]
  if (state.data.reminders[c.id]) {
    delete state.data.reminders[c.id]
    toast('Reminder removed')
  } else {
    if (Date.parse(c.startTime) <= Date.now()) return toast('This contest is already live.')
    state.data.reminders[c.id] = true
    toast('Reminder set. Keep this tab open or download the calendar file.')
    if (window.Notification?.permission === 'default') Notification.requestPermission().catch(() => {})
  }
  saveState()
  render()
}
function downloadCalendar(index) {
  const c = state.contests[index]
  const stamp = (d) => new Date(d).toISOString().replace(/[-:]/g, '').split('.')[0] + 'Z'
  const clean = (text) =>
    String(text)
      .replace(/[\r\n]/g, ' ')
      .replace(/[,;]/g, '\\$&')
  const lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Codly//Contests//EN',
    'BEGIN:VEVENT',
    'UID:' + clean(c.id) + '@codly',
    'DTSTAMP:' + stamp(Date.now()),
    'DTSTART:' + stamp(c.startTime),
    'DTEND:' + stamp(c.endTime),
    'SUMMARY:' + clean(c.name),
    'URL:' + clean(c.url),
    'BEGIN:VALARM',
    'TRIGGER:-PT15M',
    'ACTION:DISPLAY',
    'DESCRIPTION:Contest starts soon',
    'END:VALARM',
    'END:VEVENT',
    'END:VCALENDAR',
    '',
  ]
  const a = document.createElement('a')
  a.href = URL.createObjectURL(new Blob([lines.join('\r\n')], { type: 'text/calendar' }))
  a.download = 'codly-contest.ics'
  a.click()
  setTimeout(() => URL.revokeObjectURL(a.href), 1000)
}
