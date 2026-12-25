let historyTimer
const reviewVersion = 4
function clearReview() {
  state.reviewId++
  state.review = null
  state.reviewError = ''
  state.reviewLoading = false
}
function resetCoach(platform) {
  clearTimeout(historyTimer)
  clearReview()
  state.historyId++
  state.history = []
  state.historyError = ''
  state.historyLoading = false
  state.coach = { platform, handle: state.data.handles[platform] || '', manual: false, key: '' }
}
function chooseCoachPlatform(platform) {
  resetCoach(platform)
  render()
  loadHistory()
}
function jumpToReview(index) {
  const id = state.selected
  resetCoach(id)
  state.coach.handle = state.profiles[id].username
  state.history = profileRounds
  state.coach.key = historyKey(profileRounds[index])
  navigate('Analysis')
}
function latestReport(platform) {
  const handle = state.data.handles[platform]
  if (!handle || !coachIds.includes(platform)) return null
  return Object.values(state.data.reports)
    .filter(
      (report) =>
        report.platformId === platform &&
        report.handle === handle &&
        (platform !== 'leetcode' || report.round || report.contestResult),
    )
    .sort(
      (a, b) =>
        (b.viewedAt || Date.parse(b.createdAt) || 0) - (a.viewedAt || Date.parse(a.createdAt) || 0),
    )[0]
}
function rememberReport(key) {
  const { platformId, handle, contestId, requestedKey, manual, analysisVersion } = state.review
  // Only keep a bookmark on this device. Private plans belong to the signed-in account.
  const entry = platformId === 'leetcode' ? state.review : {
    platformId, handle, contestId, requestedKey, manual, analysisVersion,
    headline: state.review.metrics?.contestName || 'Open saved review',
  }
  state.data.reports[key] = { ...entry, viewedAt: Date.now() }
  saveState()
}
function openLatest(platform) {
  if (!coachIds.includes(platform)) return
  const report = latestReport(platform)
  resetCoach(platform)
  if (report) {
    state.coach.handle = report.handle
    state.coach.key = report.requestedKey || report.contestId
    state.coach.manual = !!report.manual
    if (platform === 'leetcode')
      state.review = { ...report, cached: true }
    else if (report.analysisVersion < reviewVersion)
      state.reviewError = 'Analyze this contest again to update the saved report.'
  }
  navigate('Analysis')
  if (platform !== 'leetcode' && report?.analysisVersion >= reviewVersion)
    runReview(false, { cacheOnly: true })
}
function toggleCustom() {
  clearReview()
  state.coach.manual = !state.coach.manual
  state.coach.key = ''
  render()
  document.getElementById('custom-id')?.focus()
}
async function loadHistory() {
  const version = ++state.historyId
  const { handle, platform } = state.coach
  state.historyError = ''
  state.historyLoading = !!handle
  if (state.view === 'Analysis') updatePicker()
  if (!handle) return
  try {
    const rows = await fetchHistory(platform, handle)
    if (version === state.historyId) state.history = rows
  } catch (e) {
    if (version === state.historyId) state.historyError = e.message
  } finally {
    if (version === state.historyId) {
      state.historyLoading = false
      if (state.view === 'Analysis') updatePicker()
    }
  }
}
function updatePicker() {
  const target = document.getElementById('picker')
  if (target && !state.coach.manual) target.innerHTML = picker()
}
function picker() {
  const { key, manual, platform } = state.coach
  if (manual)
    return `<label>Custom ID<input id="custom-id" value="${esc(key)}" maxlength="64" placeholder="${{ codeforces: 'Contest ID or #1020', atcoder: 'abc403', leetcode: 'weekly-contest-448' }[platform]}"></label>`
  if (state.historyLoading) return skeleton(93)
  if (state.historyError)
    return `<div class="between"><p>${esc(state.historyError)}</p><button type="button" data-action="retryHistory">Retry</button></div>`
  if (!state.history.length) return '<p>No contests found. Check your handle or choose Custom ID.</p>'
  return `<label>Past contests<select id="past"><option value="">Choose a contest</option>${state.history.map((r) => `<option value="${esc(historyKey(r))}" ${key === historyKey(r) ? 'selected' : ''}>${esc(r.event)} · ${dateLabel(r.date)} ${r.place ? '· #' + number(r.place) : ''}</option>`).join('')}</select></label>`
}
function analysis() {
  const c = state.coach
  return `<section class="panel stack reveal">
 <div class="between wrap">${tabs(coachIds, c.platform, 'coachPlatform')}<button class="small" data-action="custom">${c.manual ? 'Past contests' : 'Custom ID'}</button></div>
 ${c.platform === 'leetcode' ? '<p class="notice">Deeper AI analysis is unavailable for LeetCode. Only rank and rating history can be verified.</p>' : ''}
 <div class="split"><label>Handle<input id="coach-handle" maxlength="64" value="${esc(c.handle)}" placeholder="Your public handle"></label><div id="picker">${picker()}</div></div>
 <div class="between wrap"><small>${c.platform === 'leetcode' ? 'History only' : 'Cached reviews are free. Each fresh AI review uses 1 of 5 daily reviews.'}</small><button class="primary" data-action="analyze" ${state.reviewLoading ? 'disabled' : ''}>${icon('auto_awesome')} ${c.platform === 'leetcode' ? 'View result' : 'Analyze contest'}</button></div></section>
 <div class="stack" id="output">${reviewOutput()}</div>`
}
const reviewSteps = ['Fetching submissions…', 'Computing contest metrics…', 'Generating mentor plan…']
const reviewProgress = [18, 56, 88]
function reviewOutput() {
  if (state.reviewLoading && state.coach.platform === 'leetcode')
    return '<div class="panel" role="status">Checking LeetCode contest history…</div>'
  if (state.reviewLoading)
    return `<div class="panel stack" role="status"><h3 id="step">${reviewSteps[state.reviewStep]}</h3><div class="progress"><i id="loading" style="--progress:${reviewProgress[state.reviewStep]}%"></i></div></div>${skeleton(200)}`
  const error = state.reviewError
    ? `<div class="notice panel between wrap"><span>${esc(state.reviewError)}</span><button data-action="analyze">Retry</button></div>`
    : ''
  if (!state.review)
    return (
      error ||
      '<div class="panel stack"><h2>Ready for a review?</h2><p>Select a past contest or enter a custom round to see your results and next steps.</p></div>'
    )
  return error + reportView(state.review)
}
function refreshOutput() {
  const output = document.getElementById('output')
  if (!output) return
  output.innerHTML = reviewOutput()
  document.querySelector('[data-action=analyze]').disabled = state.reviewLoading
}
document.addEventListener('input', (event) => {
  const field = event.target
  if (!['coach-handle', 'past', 'custom-id'].includes(field.id)) return
  clearReview()
  if (field.id === 'coach-handle') {
    state.historyId++
    state.coach.handle = field.value.trim()
    state.history = []
    state.historyError = ''
    if (!state.coach.manual) state.coach.key = ''
    clearTimeout(historyTimer)
    state.historyLoading = !!state.coach.handle
    updatePicker()
    historyTimer = setTimeout(loadHistory, 480)
  } else state.coach.key = field.value.trim()
  refreshOutput()
})
function resolveKey() {
  const { key, platform, manual } = state.coach
  if (!manual) return key
  if (platform === 'codeforces' && /^#\d+$/.test(key)) {
    const pattern = new RegExp('round\\s*#?\\s*' + key.slice(1) + '\\b', 'i')
    const matches = state.history.filter((r) => pattern.test(r.event))
    if (matches.length === 1) return historyKey(matches[0])
  }
  if (platform === 'leetcode' && /^\d+$/.test(key)) return 'weekly-contest-' + key
  return key.toLowerCase().replaceAll(' ', '-')
}
function reportKey() {
  const c = state.coach
  return JSON.stringify([c.platform, c.handle, c.key])
}
async function runReview(force = false, feedback = {}) {
  if (state.reviewLoading) return
  const { handle, platform, manual, key } = state.coach
  if (!validHandle(handle)) return toast('Enter a valid handle first.')
  if (!key) return toast(manual ? 'Enter a contest ID.' : 'Select a past contest first.')
  const active = state.review
  const contestId = active?.contestId || (feedback.cacheOnly && state.data.reports[reportKey()]?.contestId) || resolveKey()
  const round = state.history.find((r) => historyKey(r) === contestId)
  const cacheKey = reportKey()
  const previous = state.data.reports[cacheKey]
  const saved = platform === 'leetcode' && previous?.analysisVersion >= reviewVersion ? previous : null
  clearReview()
  if (platform === 'leetcode' && round) {
    state.review = {
      platformId: platform,
      handle,
      contestId,
      round,
      historyOnly: true,
      headline: round.event,
      requestedKey: key,
      manual,
      analysisVersion: reviewVersion,
    }
    rememberReport(cacheKey)
    refreshOutput()
    return
  }
  if (!force && saved) {
    state.review = { ...saved, cached: true }
    rememberReport(cacheKey)
    refreshOutput()
    return
  }
  const version = state.reviewId
  state.reviewLoading = true
  state.reviewStep = 0
  render()
  const timers = reviewSteps.slice(1).map((label, i) =>
    setTimeout(() => {
      if (version !== state.reviewId) return
      state.reviewStep = i + 1
      if (!document.getElementById('step')) return
      document.getElementById('step').textContent = label
      document.getElementById('loading').style.setProperty('--progress', reviewProgress[i + 1] + '%')
    }, [450, 1100][i]),
  )
  try {
    const report = await request('/api/v1/coach/contest-review', {
      platformId: platform,
      handle,
      contestId,
      forceRegenerate: force,
      ...feedback,
    })
    if (version !== state.reviewId) return
    state.review = {
      ...report,
      platformId: platform,
      handle,
      manual,
      requestedKey: key,
      round,
      contestId: report.contestId || contestId,
    }
    if (force || !saved) delete state.data.plans[cacheKey]
    rememberReport(cacheKey)
  } catch (error) {
    if (version !== state.reviewId) return
    state.reviewError =
      error.status === 429 ? error.message + ' Cached reports are still available.' : error.message
    if (active) state.review = active
    else if (saved) state.review = { ...saved, cached: true }
    else if (error.status === 404 && round) {
      state.reviewError = 'Detailed review unavailable. Showing the selected contest result.'
      state.review = {
        platformId: platform,
        handle,
        contestId,
        round,
        historyOnly: true,
        headline: round.event,
      }
    }
  } finally {
    timers.forEach(clearTimeout)
    if (version === state.reviewId) {
      state.reviewLoading = false
      if (state.view === 'Analysis') {
        render()
        document
          .getElementById('output')
          ?.scrollIntoView({ block: 'start', behavior: motion.matches ? 'instant' : 'smooth' })
      }
    }
  }
}
function drill(p) {
  return `<article class="item"><div><h3>${esc(p.name || p.problemId)}</h3><p>${esc([p.rating, ...(p.tags || [])].filter(Boolean).join(' · '))}</p><p>${esc(p.reason)}</p></div>${link(p.url, 'Practice')}</article>`
}
function breakdown(rows) {
  return `<section class="panel stack"><h2>Problem breakdown</h2><div class="table"><table><thead><tr><th>Task</th><th>Rating</th><th>Result</th><th>Time</th><th>Attempts</th><th>Topics</th></tr></thead><tbody>${rows
    .map((p) => {
      const status = p.solved
        ? 'AC'
        : p.verdicts?.at(-1) || p.status || (p.attempts ? 'Failed' : 'Unsolved')
      return `<tr><td>${link(p.url, [p.index, p.name].filter(Boolean).join(' · '), '')}</td><td>${number(p.rating)}</td><td class="${p.solved ? 'good' : 'warn'}">${esc(status)}</td><td>${p.timeToAcMinutes == null ? '—' : Number(p.timeToAcMinutes) + 'm'}</td><td>${number(p.attempts)}</td><td>${esc(p.tags?.join(', '))}</td></tr>`
    })
    .join('')}</tbody></table></div></section>`
}
function planProblems(r) {
  return [
    r.immediateUpsolve,
    ...(r.metrics?.problemBreakdown || []),
    ...(r.recommendedProblems || []),
    ...(r.stretchProblems || []),
  ].filter(Boolean)
}
function coachCard(r) {
  if (!r.planRevision || !r.sevenDayMicroPlan?.length) return ''
  const index = r.sevenDayMicroPlan.findIndex((_, i) => !r.completedDays.includes(i))
  if (index < 0) return '<section class="panel"><h2>All seven days complete</h2></section>'
  const tasks = r.dayTasks.filter((id, i) => id && !r.completedDays.includes(i))
  const next = planProblems(r).find((p) => p.problemId === r.dayTasks[index])
  return `<section class="panel stack" id="coach-card">
    <div class="between wrap"><h2>Your next exercise</h2>${next ? link(next.url, next.name) : ''}</div>
    <p>${esc(r.sevenDayMicroPlan[index])}</p>
    ${next?.reason ? `<small>${esc(next.reason)}</small>` : ''}
    ${r.progressNote ? `<p class="good">${esc(r.progressNote)}</p>` : ''}
    <label>${esc(r.coachQuestion || 'What helped or got in the way?')}
      <textarea id="reflection" autocomplete="off" rows="3" maxlength="400" placeholder="For example, my solution failed on disconnected graphs."></textarea>
    </label>
    ${tasks.length ? `<label>Exercise<select id="feedback-task"><option value="">Whole plan</option>${[...new Set(tasks)].map((id) => `<option value="${esc(id)}" ${id === next?.problemId ? 'selected' : ''}>${esc(id)}</option>`).join('')}</select></label>` : ''}
    <small>Adapt sends your reply to Codly. Gemini or its fallback Groq receives anonymized facts and learning signals. Each fresh AI review uses 1 of 5 daily reviews.</small>
    <div class="actions"><button class="primary" data-action="adapt">Adapt my exercise</button><button data-action="progress">Review progress</button></div>
    <small>Review progress checks new submissions and saves checked days without sending your reply.</small>
  </section>`
}
function updateExercise(adapt) {
  const r = state.review
  if (!r?.planRevision || state.reviewLoading) return
  const feedback = { planRevision: r.planRevision, completedDays: r.pendingDays || r.completedDays }
  if (adapt) {
    const reflection = document.getElementById('reflection').value.trim()
    if (!reflection) return toast('Describe what happened first.')
    feedback.reflection = reflection
    const task = document.getElementById('feedback-task')?.value
    if (task && r.dayTasks.some((id, i) => id === task && !feedback.completedDays.includes(i)))
      feedback.taskId = task
  } else feedback.reviewProgress = true
  return runReview(false, feedback)
}
function planView(items) {
  const r = state.review
  const done = r.planRevision ? r.pendingDays || r.completedDays : state.data.plans[reportKey()] || []
  const problems = planProblems(r)
  const days = items.map((step, i) => {
    const words = new Set(step.split(/[^a-zA-Z0-9_]+/))
    const problem = problems.find((p) => r.dayTasks?.length ? r.dayTasks[i] === p.problemId : words.has(p.problemId))
    const practice = problem ? link(problem.url, problem.problemId) : ''
    return `<div class="between wrap"><label><input type="checkbox" data-day="${i}" ${done.includes(i) ? 'checked' : ''} ${r.completedDays?.includes(i) ? 'disabled' : ''}><span>${esc(step)}</span></label>${practice}</div>`
  })
  return `<section class="panel stack" id="plan"><div class="between"><h2>7-day practice plan</h2><small>${done.length} / ${items.length}</small></div>${progress(done.length, items.length)}<div class="plan list">${days.join('')}</div>${r.planRevision && r.completedDays.length < items.length ? '<button data-action="progress">Review progress</button><small>Save checked days and check submissions. A fresh AI review uses one daily review.</small>' : ''}</section>`
}
document.addEventListener('change', (e) => {
  if (!e.target.matches('[data-day]')) return
  const done = [...document.querySelectorAll('[data-day]:checked')].map((el) => Number(el.dataset.day))
  if (state.review.planRevision) state.review.pendingDays = done
  else {
    state.data.plans[reportKey()] = done
    saveState()
  }
  const items = state.review.sevenDayMicroPlan
  document.getElementById('plan').outerHTML = planView(items)
  if (done.length === items.length) celebrate()
})
function reportView(r) {
  const m = r.metrics || {}
  const round = r.contestResult || m.contestResult || r.round || {}
  const limited = r.historyOnly || r.platformId === 'leetcode'
  const tasks = limited ? [] : m.problemBreakdown || r.problemBreakdown || []
  const solved = round.solvedCount ?? (limited ? null : m.solvedCount)
  const total = round.totalProblems ?? m.totalProblems
  const stats = [
    ...(limited && solved == null
      ? [['Rating', number(round.newRating)]]
      : [['Solved', solved == null ? '—' : number(solved) + (total ? ' / ' + number(total) : '')]]),
    ['Rank', round.place ? '#' + number(round.place) : number(m.rank)],
    ['Rating change', round.ratingChange ?? m.performanceTrend?.deltaRating ?? m.ratingDelta ?? '—'],
  ]
  if (!limited)
    stats.push(
      ['Accuracy', m.solveAccuracyPct == null ? '—' : m.solveAccuracyPct + '%'],
      ['First accepted', m.timeToFirstAcMinutes == null ? '—' : m.timeToFirstAcMinutes + ' min'],
      [
        'Wrong tries / task',
        m.attemptedCount && m.wrongSubmissions != null
          ? (m.wrongSubmissions / m.attemptedCount).toFixed(1)
          : '—',
      ],
    )
  const strengths =
    r.strengths || m.topicSummary?.filter((t) => t.mastery === 'strong').map((t) => t.tag) || []
  const missed = [...new Set(tasks.filter((p) => !p.solved).flatMap((p) => p.tags || []))]
  const focus = missed.length ? missed : r.weaknesses || m.weakestTags || []
  const tags = (values) =>
    values
      .slice(0, 3)
      .map(
        (t) =>
          `<span class="pill">${esc(typeof t === 'string' ? t : t.tag || t.topic || t.name)}</span>`,
      )
      .join('')
  const status = limited
    ? 'Contest history'
    : r.cached
      ? 'Cached report'
      : r.provider === 'deterministic'
        ? 'Fresh report'
        : 'Fresh AI analysis'
  const attempts = m.solvedCount + m.wrongSubmissions
  const accuracyNote =
    !limited && attempts > 0
      ? `<small>Accuracy · ${number(m.solvedCount)} accepted out of ${number(attempts)} judged submissions. Includes failed tries on unsolved tasks. Stops at the first acceptance per task.</small>`
      : ''
  const summary = `<section class="panel stack reveal"><div class="between wrap"><span class="pill">${icon(r.cached ? 'offline_pin' : 'insights')}${status}</span><small>${esc(r.handle)} · ${esc(round.event || m.contestName || r.contestId)}</small>${r.cached && !limited ? '<button class="small" data-action="regenerate">Regenerate</button>' : ''}</div><h2>${esc(limited ? round.event || r.contestId : r.headline)}</h2><p>${esc(limited ? 'Only confirmed contest history is shown for this round.' : r.rankCostAnalysis)}</p><div class="report-stats">${stats.map(([name, v]) => metric(name, v)).join('')}</div>${accuracyNote}
 ${limited || m.signals?.lowDataMode ? '' : `<div class="actions">${strengths.length ? '<b class="good">Strengths</b>' + tags(strengths) : ''}${focus.length ? '<b class="warn">Focus</b>' + tags(focus) : ''}</div>`}</section>`
  if (limited) return summary
  const stretch = r.stretchProblems || []
  const missedTopics = tasks.some((p) => !p.solved && p.tags?.length)
  const harder = stretch.length
    ? `<section class="panel stack"><h2>Above your rating</h2><p>Practice topics you missed at 100–200 points above your rating of ${number(m.userRating)}.</p><div class="list">${stretch.map(drill).join('')}</div></section>`
    : missedTopics && m.userRating > 0
      ? '<section class="panel"><h2>Above your rating</h2><p>No verified matches for the missed topics at +100 to +200 in this report.</p></section>'
      : ''
  return (
    summary +
    coachCard(r) +
    (tasks.length ? breakdown(tasks) : '') +
    (r.immediateUpsolve
      ? `<section class="panel"><h2 class="good">Next upsolve</h2>${drill(r.immediateUpsolve)}</section>`
      : '') +
    (r.recommendedProblems?.length
      ? `<section class="panel"><h2>Recommended practice</h2><div class="list">${r.recommendedProblems.map(drill).join('')}</div></section>`
      : '') +
    harder +
    (r.sevenDayMicroPlan?.length === 7 ? planView(r.sevenDayMicroPlan) : '')
  )
}
