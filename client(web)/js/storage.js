const prefix = 'codly.web.'
function read(key, fallback = null) {
  try {
    return JSON.parse(localStorage.getItem(prefix + key)) ?? fallback
  } catch {
    return fallback
  }
}
function save(key, value) {
  try {
    if (value === null) localStorage.removeItem(prefix + key)
    else localStorage.setItem(prefix + key, JSON.stringify(value))
  } catch {
    toast('Storage is unavailable. Changes will last for this visit.')
  }
}
// Never restore tokens or user-entered connection URLs from earlier versions.
save('session', null)
const preferences = read('config', {})
const config = {
  theme: preferences.theme === 'light' ? 'light' : 'dark',
  accent: Object.hasOwn(accents, preferences.accent) ? preferences.accent : 'monochrome',
}
const state = {
  session: null,
  view: 'Home',
  selected: 'codeforces',
  filter: 'all',
  rivalPlatform: 'codeforces',
  data: {},
  profiles: {},
  activity: {},
  leaderboard: [],
  contests: [],
  potd: null,
  warnings: [],
  busy: false,
  error: '',
  syncId: 0,
  review: null,
  history: [],
  historyError: '',
  historyLoading: false,
  reviewLoading: false,
  reviewError: '',
  historyId: 0,
  reviewId: 0,
  coach: { platform: 'codeforces', handle: '', key: '', manual: false },
  modalId: 0,
}
function accountKey() {
  return 'account.' + state.session.user.id
}
function saveState() {
  if (state.session) save(accountKey(), state.data)
}
function loadAccount() {
  state.syncId++
  state.historyId++
  state.reviewId++
  state.data = read(accountKey(), {
    handles: {},
    order: [...platformIds],
    goal: 3,
    reminders: {},
    plans: {},
    reports: {},
    rivals: Object.fromEntries(platformIds.map((id) => [id, []])),
  })
  Object.assign(state, {
    profiles: {},
    nextActivityRefresh: {},
    activityErrors: {},
    activity: {},
    leaderboard: [],
    contests: [],
    potd: null,
    syncedAt: null,
    stale: false,
    warnings: [],
    error: '',
    review: null,
    reviewLoading: false,
    reviewError: '',
    history: [],
    historyLoading: false,
    historyError: '',
    busy: false,
  })
  // Never present cached live results as a new sync.
  if (state.data.snapshot) {
    const { profiles, activity, leaderboard, contests, potd, syncedAt } = state.data.snapshot
    Object.assign(state, { profiles, activity, leaderboard, contests, potd, syncedAt })
    state.stale = true
  }
  state.selected = state.data.order.find((id) => state.data.handles[id]) || 'codeforces'
  state.rivalPlatform = state.selected
  state.view = 'Home'
  resetCoach(coachIds.includes(state.selected) ? state.selected : 'codeforces')
}
function applyTheme() {
  const root = document.documentElement
  root.dataset.theme = config.theme
  const dark = config.theme === 'dark'
  const colors = accents[config.accent]
  root.style.setProperty('--accent', colors[dark ? 2 : 1])
  root.style.setProperty('--tint', colors[dark ? 4 : 3])
  save('config', config)
}
