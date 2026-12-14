const motion = matchMedia('(prefers-reduced-motion: reduce)')
function animateView() {
  if (motion.matches) return
  const cards = document.querySelectorAll('main .reveal')
  if (window.gsap && cards.length)
    gsap.from(cards, {
      opacity: 0,
      y: 14,
      duration: 0.36,
      stagger: 0.045,
      ease: 'power2.out',
      clearProps: 'transform,opacity',
    })
  for (const node of document.querySelectorAll('[data-count]')) {
    const goal = Number(node.dataset.count)
    const start = performance.now()
    function step(t) {
      if (!node.isConnected) return
      const progress = Math.min(1, (t - start) / 600)
      node.textContent = number(Math.round(goal * (1 - (1 - progress) ** 3)))
      if (progress < 1) requestAnimationFrame(step)
    }
    requestAnimationFrame(step)
  }
  if (!matchMedia('(hover:hover)').matches) return
  for (const card of document.querySelectorAll('.profile')) {
    card.onpointermove = (e) => {
      const r = card.getBoundingClientRect()
      card.style.transform = `perspective(700px) translateY(-4px) rotateX(${(0.5 - (e.clientY - r.top) / r.height) * 8}deg) rotateY(${((e.clientX - r.left) / r.width - 0.5) * 8}deg)`
    }
    card.onpointerleave = () => (card.style.transform = '')
  }
}
function celebrate() {
  if (!motion.matches)
    window.confetti?.({
      particleCount: 65,
      spread: 70,
      origin: { y: 0.7 },
      disableForReducedMotion: true,
    })
}
