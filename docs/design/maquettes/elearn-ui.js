(() => {
  if (window.__elearnUI) return; window.__elearnUI = 1;
  const V = '0.468.0';
  const reduce = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
  const cache = {};
  class Ic extends HTMLElement {
    static get observedAttributes() { return ['n', 's']; }
    connectedCallback() { this.r(); }
    attributeChangedCallback() { this.r(); }
    r() {
      let n = this.getAttribute('n') || 'circle';
      const s = this.getAttribute('s') || '20';
      const d = this.closest('[dir]'); const rtl = d && d.getAttribute('dir') === 'rtl';
      const m = { back: rtl ? 'arrow-right' : 'arrow-left', fwd: rtl ? 'arrow-left' : 'arrow-right', chev: rtl ? 'chevron-left' : 'chevron-right', chevb: rtl ? 'chevron-right' : 'chevron-left', logout: 'log-out' };
      n = m[n] || n;
      Object.assign(this.style, { display: 'inline-flex', flex: 'none', width: s + 'px', height: s + 'px' });
      this.setAttribute('aria-hidden', 'true');
      if (this._n === n + s) return; this._n = n + s; const key = n + s;
      const p = cache[n] || (cache[n] = fetch(`https://unpkg.com/lucide-static@${V}/icons/${n}.svg`).then(r => r.ok ? r.text() : '').catch(() => ''));
      p.then(svg => { if (this._n !== key) return; this.innerHTML = svg.replace(/width="24"/, `width="${s}"`).replace(/height="24"/, `height="${s}"`).replace(/class="[^"]*"/, 'style="display:block"'); });
    }
  }
  customElements.define('e-ic', Ic);
  new MutationObserver(ms => { for (const x of ms) x.target.querySelectorAll && x.target.querySelectorAll('e-ic').forEach(e => e.r()); })
    .observe(document.documentElement, { attributes: true, attributeFilter: ['dir'], subtree: true });

  // Pseudo QR (visual stand-in; production uses a real encoder)
  class Qr extends HTMLElement {
    static get observedAttributes() { return ['t', 's']; }
    connectedCallback() { this.r(); }
    attributeChangedCallback() { this.r(); }
    r() {
      const t = this.getAttribute('t') || 'eLearn', s = +(this.getAttribute('s') || 160), N = 25;
      let h = 2166136261; for (const c of t) { h ^= c.charCodeAt(0); h = Math.imul(h, 16777619); }
      const rnd = () => { h ^= h << 13; h ^= h >>> 17; h ^= h << 5; return (h >>> 0) / 4294967296; };
      const fin = (x, y) => [[0, 0], [N - 7, 0], [0, N - 7]].some(([a, b]) => x >= a && x < a + 7 && y >= b && y < b + 7);
      let r = '';
      for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) { if (!fin(x, y) && rnd() > 0.52) r += `<rect x="${x}" y="${y}" width="1" height="1"/>`; }
      const f = (a, b) => `<rect x="${a}" y="${b}" width="7" height="7"/><rect x="${a + 1}" y="${b + 1}" width="5" height="5" fill="#fff"/><rect x="${a + 2}" y="${b + 2}" width="3" height="3"/>`;
      r += f(0, 0) + f(N - 7, 0) + f(0, N - 7);
      this.innerHTML = `<svg viewBox="-1 -1 ${N + 2} ${N + 2}" width="${s}" height="${s}" shape-rendering="crispEdges" style="display:block;background:#fff" fill="#202024" role="img" aria-label="QR code">${r}</svg>`;
      this.style.display = 'inline-block'; this.style.direction = 'ltr';
    }
  }
  customElements.define('e-qr', Qr);

  // Sober confetti burst on connect (and whenever attribute k changes)
  class Confetti extends HTMLElement {
    static get observedAttributes() { return ['k']; }
    connectedCallback() { Object.assign(this.style, { position: 'absolute', inset: '0', pointerEvents: 'none', overflow: 'hidden', zIndex: '30' }); this.fire(); }
    attributeChangedCallback() { if (this.isConnected) this.fire(); }
    fire() {
      if (reduce()) return;
      const cols = ['#DA6A6C', '#E0CA90', '#0C96CD', '#2D7B54', '#088488', '#19779E'];
      const W = this.clientWidth || 360;
      for (let i = 0; i < 26; i++) {
        const p = document.createElement('i'); const sz = 6 + Math.random() * 6;
        Object.assign(p.style, { position: 'absolute', top: '30%', left: (W / 2) + 'px', width: sz + 'px', height: (i % 3 ? sz : sz * .45) + 'px', background: cols[i % cols.length], borderRadius: i % 2 ? '50%' : '2px' });
        this.appendChild(p);
        const dx = (Math.random() - .5) * W * 0.9, dy = -80 - Math.random() * 120;
        p.animate([{ transform: 'translate(0,0) rotate(0)', opacity: 1 }, { transform: `translate(${dx * .6}px,${dy}px) rotate(180deg)`, opacity: 1, offset: .35 }, { transform: `translate(${dx}px,${260 + Math.random() * 160}px) rotate(${360 + Math.random() * 360}deg)`, opacity: 0 }], { duration: 1300 + Math.random() * 500, easing: 'cubic-bezier(.2,.7,.3,1)', fill: 'forwards' }).onfinish = () => p.remove();
      }
    }
  }
  customElements.define('e-confetti', Confetti);

  // Entrance animation wrapper (toasts, sheets, success marks)
  class Pop extends HTMLElement {
    connectedCallback() {
      this.style.display = this.getAttribute('inline') != null ? 'inline-block' : 'block';
      if (reduce()) return;
      const k = this.getAttribute('fx') || 'up';
      const fr = k === 'scale' ? [{ transform: 'scale(.6)', opacity: 0 }, { transform: 'scale(1.06)', opacity: 1, offset: .7 }, { transform: 'scale(1)', opacity: 1 }]
        : k === 'fade' ? [{ opacity: 0 }, { opacity: 1 }]
          : [{ transform: 'translateY(14px)', opacity: 0 }, { transform: 'none', opacity: 1 }];
      this.animate(fr, { duration: k === 'scale' ? 420 : 240, easing: 'cubic-bezier(.2,.8,.2,1)' });
    }
  }
  customElements.define('e-pop', Pop);

  // Skeleton shimmer
  class Sk extends HTMLElement {
    connectedCallback() {
      Object.assign(this.style, { display: 'block', background: 'linear-gradient(90deg,#E7E3DC 0%,#F1EEE8 50%,#E7E3DC 100%)', backgroundSize: '200% 100%', borderRadius: this.getAttribute('r') || '8px', height: this.getAttribute('h') || '14px', width: this.getAttribute('w') || '100%' });
      if (!reduce()) this.animate([{ backgroundPosition: '100% 0' }, { backgroundPosition: '-100% 0' }], { duration: 1400, iterations: Infinity });
    }
  }
  customElements.define('e-sk', Sk);
})();
