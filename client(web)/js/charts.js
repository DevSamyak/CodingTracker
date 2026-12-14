let chart
function drawRatings(points) {
  const canvas = document.getElementById('ratings')
  if (!canvas) return
  const rows = points
    .filter((p) => Number.isFinite(p.rating))
    .sort((a, b) => new Date(a.date) - new Date(b.date))
  if (!rows.length) {
    canvas.parentElement.innerHTML = '<p>No rating history yet.</p>'
    return
  }
  const color = getComputedStyle(document.documentElement).getPropertyValue('--accent').trim()
  if (!window.Chart) {
    const values = rows.map((p) => p.rating)
    const min = Math.min(...values),
      range = Math.max(...values) - min || 1
    const coords = rows.map((p, i) => [
      10 + (i * 640) / Math.max(1, rows.length - 1),
      165 - (p.rating - min) * 145,
    ])
    canvas.parentElement.innerHTML = `<svg viewBox="0 0 660 180" width="100%" height="100%"><polyline points="${coords.join(' ')}" stroke="${color}" fill="none" stroke-width="3"/>${coords.map(([x, y], i) => `<circle cx="${x}" cy="${y}" r="4" fill="${color}"><title>${esc(rows[i].label)} · ${dateLabel(rows[i].date)} · ${rows[i].rating}</title></circle>`).join('')}</svg>`
    return
  }
  const gradient = canvas.getContext('2d').createLinearGradient(0, 0, 0, 220)
  gradient.addColorStop(0, color + '45')
  gradient.addColorStop(1, color + '00')
  chart = new Chart(canvas, {
    type: 'line',
    data: {
      labels: rows.map((p) => dateLabel(p.date)),
      datasets: [
        {
          label: 'Rating',
          data: rows.map((p) => p.rating),
          fill: true,
          backgroundColor: gradient,
          borderColor: color,
          tension: 0.32,
          borderWidth: 2,
          pointRadius: rows.length > 40 ? 0 : 3,
        },
      ],
    },
    options: {
      responsive: true,
      maintainAspectRatio: false,
      animation: motion.matches ? false : { duration: 550 },
      interaction: { mode: 'index', intersect: false },
      plugins: {
        legend: { display: false },
        tooltip: { callbacks: { afterTitle: ([ctx]) => rows[ctx.dataIndex].label || '' } },
      },
      scales: {
        x: { ticks: { maxTicksLimit: 5 }, grid: { display: false } },
        y: { ticks: { maxTicksLimit: 5 } },
      },
    },
  })
}
function heatmap(days) {
  const end = (7 - new Date().getDay()) % 7
  const cells = Array.from({ length: 112 }, (_, i) => {
    const offset = end - 111 + i,
      key = dayKey(offset),
      n = days[key] || 0
    const label = key + ' · ' + n + ' activities'
    return `<span class="day level-${Math.min(Number(n), 4)}" data-label="${esc(label)}" title="${esc(label)}" style="visibility:${offset > 0 ? 'hidden' : 'visible'}"></span>`
  }).join('')
  return `<section class="heat panel"><div class="between"><h3>Activity</h3><small id="day-info">Last 16 weeks</small></div><div class="calendar"><div class="week"><small>Mon</small><small>Wed</small><small>Fri</small></div><div class="grid-days">${cells}</div></div><div class="scale"><small>Less</small>${[0, 1, 2, 3, 4].map((n) => `<i class="day level-${n}"></i>`).join('')}<small>More</small></div></section>`
}
