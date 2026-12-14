function chooseRivalPlatform(id) {
  state.rivalPlatform = id
  render()
}
function rivals() {
  const id = state.rivalPlatform,
    me = state.profiles[id]
  const rows = state.leaderboard.filter((p) => p.platformId === id)
  if (me) rows.push(me)
  rows.sort((a, b) => b.rating - a.rating || b.problemsSolved - a.problemsSolved)
  const top = rows.find((p) => p !== me)
  const gap = me && top ? me.rating - top.rating : 0
  const total = me && top ? me.rating + top.rating : 0
  return `<div class="between wrap">${tabs(platformIds, id, 'rivalPlatform')}<button data-action="addRival" class="primary">${icon('add')} Add rival</button></div>
 ${state.busy ? skeleton(160) : me && top ? `<section class="panel stack reveal"><h2>Head to head</h2><div class="versus"><div>${esc(me.username)}<strong>${number(me.rating)}</strong></div><span class="pill">vs</span><div>${esc(top.username)}<strong>${number(top.rating)}</strong></div></div>${progress(me.rating, total)}<p>${!gap ? 'Even ratings' : `You’re ${number(Math.abs(gap))} rating points ${gap > 0 ? 'ahead of' : 'behind'} ${esc(top.username)}.`}</p></section>` : `<section class="panel between"><p>${me ? 'Add a rival to compare ratings.' : 'Connect a ' + platforms[id].name + ' handle to compare ratings.'}</p>${me ? '' : '<button data-action="settings">Connect</button>'}</section>`}
 <section class="panel reveal"><h2>Leaderboard</h2><div class="list">${rows.map((p, index) => `<div class="item ${p === me ? 'me' : ''}"><div class="row wrap"><small class="mono">#${index + 1}</small>${badge(id)}<b>${esc(p.username)}</b>${p === me ? '<span class="pill">YOU</span>' : ''}</div><div class="actions"><small>${number(p.problemsSolved)} solved</small><b class="mono">${number(p.rating)}</b>${p === me ? '' : iconButton('deleteRival', 'delete_outline', 'Remove ' + p.username, p.username)}</div></div>`).join('') || '<p>No rivals yet.</p>'}</div>
 ${state.data.rivals[id]
   .filter((r) => !rows.some((p) => p.username.toLowerCase() === r.toLowerCase()))
   .map(
     (r) =>
       `<div class="between"><small>${esc(r)} · Pending profile</small>${iconButton('deleteRival', 'delete_outline', 'Remove ' + r, r)}</div>`,
   )
   .join('')}</section>`
}
function rivalDialog() {
  const id = state.rivalPlatform
  openSheet(
    'Add a rival',
    `<form id="rival-form" class="stack"><label>${platforms[id].name} handle<input name="handle" required maxlength="64" autocomplete="off"></label><p role="alert"></p><button class="primary">Add rival</button></form>`,
  )
  const form = document.getElementById('rival-form')
  form.handle.focus()
  form.onsubmit = (e) => {
    e.preventDefault()
    const handle = form.handle.value.trim()
    const list = state.data.rivals[id]
    if (
      !validHandle(handle) ||
      [...list, state.data.handles[id]].some((h) => h?.toLowerCase() === handle.toLowerCase())
    ) {
      form.querySelector('p').textContent = 'Enter a valid handle you haven’t added yet.'
      return
    }
    list.push(handle)
    saveState()
    closeSheet()
    syncAll()
  }
}
function removeRival(handle) {
  const id = state.rivalPlatform
  state.data.rivals[id] = state.data.rivals[id].filter((r) => r.toLowerCase() !== handle.toLowerCase())
  state.leaderboard = state.leaderboard.filter((p) => p.platformId !== id || p.username !== handle)
  if (state.data.snapshot) state.data.snapshot.leaderboard = state.leaderboard
  saveState()
  render()
}
