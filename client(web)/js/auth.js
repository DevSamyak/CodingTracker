let clientId = ''
let checkingSession = true
let signingIn = false
let googleReady = false
let authVersion = 0

function expired() {
  return !!state.session && !(state.session.expiresAt > Date.now())
}

function endSession(timedOut = false) {
  authVersion++
  clearTimeout(historyTimer)
  state.syncId++
  state.historyId++
  state.reviewId++
  state.session = null
  state.profiles = {}
  state.leaderboard = []
  state.activity = {}
  state.coach = { platform: 'codeforces', handle: '', key: '', manual: false }
  state.data = {}
  state.review = null
  state.history = []
  profileRounds = []
  closeSheet()
  // A restored session skipped loading Google Identity Services on startup.
  if (!checkingSession && !clientId) restoreSession()
  else render()
  if (timedOut) toast('Session expired. Please sign in again.')
}

async function logout(clearDevice = false) {
  if (
    clearDevice &&
    !confirm(
      'Sign out and remove all Codly handles, reports, plans and reminders for this account from this browser?',
    )
  )
    return
  const key = accountKey()
  try {
    await request('/api/v1/auth/logout', {}, { publicRequest: true })
    if (clearDevice) {
      save(key, null)
    } else {
      // Keep user-entered settings and checklist progress, drop downloaded data.
      const data = read(key)
      if (data) {
        delete data.snapshot
        data.reports = {}
        save(key, data)
      }
    }
    window.google?.accounts.id.disableAutoSelect()
    endSession()
    save('session-change', Date.now())
  } catch {
    toast('Could not sign out. Check your connection and try again.')
  }
}

function startSession(result) {
  if (!result?.user?.id || !(result.expiresAt > Date.now())) throw new Error('Invalid session')
  state.session = result
  loadAccount()
  syncAll()
}

function unavailable() {
  const target = document.getElementById('google')
  if (target)
    target.innerHTML =
      '<div class="stack"><p id="sign-in-message">Google sign-in is temporarily unavailable.</p><button data-action="retry-login">Try again</button></div>'
}

async function restoreSession() {
  checkingSession = true
  clientId = ''
  if (state.session) endSession()
  const version = ++authVersion
  render()
  try {
    const info = await request('/api/v1/auth/config', null, { publicRequest: true })
    if (version !== authVersion || !info.clientId) return
    // Older API versions omit the hint. Only /me can validate a saved session.
    if (info.hasSession !== false) {
      try {
        const result = await request('/api/v1/auth/me', null, { publicRequest: true })
        if (version === authVersion) startSession(result)
        return
      } catch (error) {
        if (error.status !== 401 || version !== authVersion) return
      }
    }
    clientId = info.clientId
  } catch {
    // The finally block shows the retry button while sign-in is unavailable.
  } finally {
    if (version === authVersion) {
      checkingSession = false
      if (!state.session) mountGoogle()
    }
  }
}

async function googleLogin(response) {
  if (signingIn || state.session) return
  signingIn = true
  const version = authVersion
  try {
    const result = await request(
      '/api/v1/auth/google',
      { idToken: response.credential },
      { publicRequest: true },
    )
    if (version !== authVersion) return
    startSession(result)
    save('session-change', Date.now())
  } catch {
    toast('Google sign-in failed. Please try again.')
  } finally {
    signingIn = false
  }
}

function mountGoogle() {
  const target = document.getElementById('google')
  if (!target || checkingSession) return
  if (!clientId) return unavailable()
  if (!window.google?.accounts?.id) {
    if (document.getElementById('gis')) return
    const script = document.createElement('script')
    script.id = 'gis'
    script.src = 'https://accounts.google.com/gsi/client'
    script.onload = mountGoogle
    script.onerror = () => {
      script.remove()
      unavailable()
    }
    document.head.append(script)
    return
  }
  if (!googleReady) {
    google.accounts.id.initialize({ client_id: clientId, callback: googleLogin })
    googleReady = true
  }
  target.replaceChildren()
  google.accounts.id.renderButton(target, {
    theme: 'outline',
    text: 'continue_with',
    shape: 'pill',
    size: 'large',
    width: Math.min(400, target.clientWidth),
  })
}

// Recheck the cookie when another tab signs in or out.
window.addEventListener('storage', (event) => {
  if (event.key === prefix + 'session-change') restoreSession()
})
window.addEventListener('pageshow', (event) => {
  if (event.persisted) restoreSession()
})

function signIn() {
  return `<main class="entry"><section class="gate">
 <div class="auth">
 <div class="between">${logo()}<div class="row">${iconButton('theme', config.theme === 'dark' ? 'light_mode' : 'dark_mode', 'Switch theme')}</div></div>
 <div class="intro">
 <h1>Level up your<br><span>coding game.</span></h1>
 <p>Track your competitive programming progress across four platforms in one place.</p>
 <div class="features">${[
   ['data_object', '4 platforms'],
   ['show_chart', 'Rating graphs'],
   ['sports_martial_arts', 'Rival tracking'],
   ['auto_awesome', 'AI coach'],
 ]
   .map(([i, t]) => `<div>${icon(i)}${t}</div>`)
   .join('')}</div>
 <div class="signin-buttons">
 <div id="google" role="status">Connecting to Google…</div>
 <small>Continue to sign in or create your Codly account.</small>
 </div>
 </div>
 <div class="support">${platformIds.map((id) => `<span title="${platforms[id].name}">${badge(id)}${platforms[id].name}</span>`).join('')}</div>
 </div>
 <div class="art" role="img" aria-label="A coder in a yellow hoodie overlooking a moonlit mountain lake"><i></i><i></i><i></i></div>
 </section></main>`
}
