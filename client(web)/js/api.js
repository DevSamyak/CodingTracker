async function request(path, body, { publicRequest = false } = {}) {
  const session = state.session
  const headers = { Accept: 'application/json' }
  if (body) headers['Content-Type'] = 'application/json'
  if (!publicRequest && (!session || expired())) {
    if (session) endSession(true)
    throw new Error('Sign in to continue.')
  }
  headers['X-Codly-Web'] = '1'
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 65000)
  try {
    const response = await fetch(path, {
      credentials: 'same-origin',
      cache: 'no-store',
      method: body ? 'POST' : 'GET',
      headers,
      body: body ? JSON.stringify(body) : undefined,
      signal: controller.signal,
      redirect: 'error',
    })
    const result = await response.json().catch(() => null)
    if (response.status === 401 && state.session === session && session && !publicRequest)
      endSession(true)
    if (!response.ok) {
      const message = result?.error?.message || result?.detail
      const error = new Error(
        typeof message === 'string' ? message : `Request failed (${response.status})`,
      )
      error.status = response.status
      throw error
    }
    if (!result) throw new Error('Unexpected response from the server.')
    return result
  } catch (error) {
    if (error.name === 'AbortError') throw new Error('The server timed out. Try again.')
    if (error instanceof TypeError) throw new Error('Cannot reach the server. Check your connection.')
    throw error
  } finally {
    clearTimeout(timeout)
  }
}
async function health() {
  const timer = setTimeout(() => toast('Connecting to Codly…'), 3000)
  try {
    const result = await request('/health')
    if (result.status !== 'ok') throw new Error('Server is not ready.')
    return result
  } finally {
    clearTimeout(timer)
  }
}
function profilePath(platform, handle) {
  return '/api/v1/profiles/' + platform + '/' + encodeURIComponent(handle)
}
function historyKey(round) {
  if (round.contestId || round.contest_id) return String(round.contestId || round.contest_id)
  if (/^(biweekly|weekly) contest \d+$/i.test(round.event))
    return round.event.toLowerCase().replaceAll(' ', '-')
  if (round.date) return 'history:' + Math.floor(new Date(round.date).getTime() / 1000)
  return 'event:' + round.event
}
async function fetchHistory(id, handle) {
  const data = await request(profilePath(id, handle) + '/contest-history?limit=20')
  return data.entries || []
}
async function syncProfiles(force, seq) {
  const items = []
  for (const platformId of platformIds) {
    const owner = state.data.handles[platformId]
    for (const handle of [owner, ...state.data.rivals[platformId]].filter(Boolean))
      items.push({ platformId, handle })
  }
  if (!items.length) return
  const data = await request('/api/v1/profiles/batch?force=' + force, { items })
  if (seq !== state.syncId) return
  const mine = [],
    others = []
  for (const row of data.results) {
    if (!row.profile) {
      state.warnings.push(row.handle + ' · ' + (row.error?.message || 'Profile unavailable'))
      continue
    }
    const profile = row.profile
    if (state.data.handles[row.platformId] === row.handle) {
      state.profiles[row.platformId] = profile
      mine.push(row)
    } else others.push(profile)
  }
  state.leaderboard = others
  state.stale = Boolean(data.stale || mine.some((r) => r.profile.isStale))
  state.warnings.push(...(data.degradedProviders || []))
  await Promise.all(mine.map(({ platformId, handle }) => loadActivity(platformId, handle, seq)))
}

async function loadActivity(id, handle, seq) {
  state.nextActivityRefresh[id] = Date.now() + 10 * 60000
  try {
    const activity = await request(
      profilePath(id, handle) +
        '/activity?limit=10000&tzOffsetMinutes=' +
        -new Date().getTimezoneOffset(),
    )
    if (seq !== state.syncId || handle !== state.data.handles[id]) return
    state.activity[id] = activity.days || {}
    state.nextActivityRefresh[id] = Date.now() + 10 * 60000
    delete state.activityErrors[id]
  } catch {
    if (seq !== state.syncId) return
    state.activityErrors[id] = true
    // Back off after an unavailable provider, keeping last known data visible.
    state.nextActivityRefresh[id] = Date.now() + 60000
  }
}

async function refreshDailyActivity() {
  const card = document.getElementById('goal')
  if (!card || state.busy) return
  const id = card.dataset.platform
  const handle = state.data.handles[id]
  if (!handle || !state.profiles[id]) return
  const midnight = card.dataset.dayKey && card.dataset.dayKey !== dayKey()
  if (!midnight && Date.now() < state.nextActivityRefresh[id]) return
  if (midnight) card.outerHTML = goalCard(id)
  const seq = state.syncId
  await loadActivity(id, handle, seq)
  if (seq !== state.syncId) return
  if (state.data.snapshot) {
    state.data.snapshot.activity = state.activity
    saveState()
  }
  const current = document.getElementById('goal')
  if (current?.dataset.platform !== id) return
  current.outerHTML = goalCard(id)
  document.getElementById('hub').outerHTML = activityHub(state.profiles[id])
}

async function syncAll(force = false) {
  const seq = ++state.syncId
  state.busy = true
  state.stale = false
  state.error = ''
  state.warnings = []
  render()
  try {
    await health()
    if (seq !== state.syncId) return
    const results = await Promise.allSettled([
      syncProfiles(force, seq),
      request('/api/v1/contests?platforms=' + platformIds.join(',') + '&force=' + force),
      state.data.handles.leetcode ? request('/api/v1/potd') : null,
    ])
    if (seq !== state.syncId) return
    const calendar = results[1].value
    if (calendar) {
      state.contests = calendar.contests || []
      state.stale ||= calendar.stale
      state.warnings.push(...(calendar.warnings || []).map((w) => w.message || w.platformId))
    }
    if (results[2].value) state.potd = results[2].value.leetcode
    for (const result of results.slice(0, 2))
      if (result.status === 'rejected') state.warnings.push(result.reason.message)
    if (seq === state.syncId) {
      state.syncedAt = Date.now()

      const { profiles, activity, leaderboard, contests, potd, syncedAt } = state
      state.data.snapshot = { profiles, activity, leaderboard, contests, potd, syncedAt }
      saveState()
    }
  } catch (error) {
    if (seq === state.syncId) {
      state.error = error.message
      state.stale = true
    }
  } finally {
    if (seq === state.syncId) {
      state.busy = false
      render()
    }
  }
}
