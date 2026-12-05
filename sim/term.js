// The terminal of f1emu's page: a shell on a pretend laptop, docked under the device.
// view.js loads this when a terminal is first opened.
//
// The proxy has the shell (`LaptopShell` in f1emu) and passes bytes both ways over a
// WebSocket. This is the other end: a small terminal, written here because the page
// loads nothing from the internet. It knows what a shell and the usual tools send to
// an xterm: UTF-8 text with wide and combining characters, colours and styles, cursor
// movement, erasing, inserting and deleting, scrolling inside a region, the second
// screen of vi and less, line-drawing characters, bracketed paste. It keeps the lines
// that scrolled away. It does not report the mouse, and lines are not wrapped anew
// when its size changes.

const LINE = 17;      // px, the height of a row
const KEEP = 2000;    // lines of the past to scroll back to
// Colours are red, green and blue from 0 to 255.
const rgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16));
const FG = rgb('#C9CED6'), BG = rgb('#0E1014'), PALE = rgb('#8A9099');
const COLORS = ['#2A2F37', '#FF6B5E', '#58E06F', '#FFE14F', '#4C8DFF', '#D58CFF', '#4DE0E0', '#C9CED6',
                '#8A9099', '#FF948A', '#8CF5A0', '#FFEC8A', '#8DBBFF', '#E4B3FF', '#8EEFEF', '#FFFFFF'].map(rgb);
// One of xterm's 256 colours: the 16 above, a cube of 6x6x6, 24 greys.
const color = n => {
  n &= 255;
  if (n < 16) return COLORS[n];
  if (n > 231) return Array(3).fill((n - 232) * 10 + 8);
  return [36, 6, 1].map(step => Math.floor((n - 16) / step) % 6).map(v => (v ? v * 40 + 55 : 0));
};
// How bright the eye takes a colour to be, from 0 to 1 (WCAG's relative luminance).
const light = c => c.reduce((sum, v, i) => {
  v /= 255;
  return sum + [0.2126, 0.7152, 0.0722][i] * (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
}, 0);

// How a character looks. There is one object per look, so two cells look alike
// exactly when they hold the same pen, and a run of them is one element.
const pens = new Map();
const pen = look => {
  const key = [look.fg, look.bg, look.bold, look.dim, look.italic, look.under, look.inverse].map(v => v || '').join('|');
  let p = pens.get(key);
  if (!p) {
    // A program that paints in millions of colours must not fill the memory with them.
    if (pens.size > 4096) {
      pens.clear();
      pens.set(PLAIN.key, PLAIN);
    }
    let fg = look.fg || FG, bg = look.bg || BG;
    if (look.inverse) [fg, bg] = [bg, fg];
    // Programs pick pairs for a palette with dark colours: blue on green in `ls`, white
    // on red in menus. These colours are bright, to be read on a dark ground, and such
    // text would vanish. It is drawn dark or pale instead.
    const [a, b] = [light(fg), light(bg)];
    if ((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) < 2) fg = b > 0.25 ? BG : PALE;
    p = { ...look, key,
          css: (fg === FG ? '' : `color:rgb(${fg});`) + (bg === BG ? '' : `background:rgb(${bg});`) +
               (look.bold ? 'font-weight:bold;' : '') + (look.dim ? 'opacity:.6;' : '') +
               (look.italic ? 'font-style:italic;' : '') + (look.under ? 'text-decoration:underline;' : '') };
    pens.set(key, p);
  }
  return p;
};
const PLAIN = pen({});

// Characters two cells wide (East Asian, emoji) and ones that take none (accents, joiners).
const WIDE = /[\u1100-\u115F\u2E80-\uA4CF\uAC00-\uD7A3\uF900-\uFAFF\uFE30-\uFE4F\uFF00-\uFF60\uFFE0-\uFFE6\u{1F300}-\u{1F64F}\u{1F900}-\u{1F9FF}\u{20000}-\u{3FFFD}]/u;
const JOINED = /[\p{Mn}\p{Me}\u200B-\u200D\uFE00-\uFE0F]/u;
// The VT100's line-drawing set, which curses programs switch to for boxes.
const DRAWN = { j: '┘', k: '┐', l: '┌', m: '└', n: '┼', q: '─', t: '├', u: '┤', v: '┴', w: '┬', x: '│',
                a: '▒', '`': '◆', f: '°', g: '±', o: '⎺', s: '⎽', y: '≤', z: '≥', '~': '·', 0: '█' };
const clamp = (v, low, high) => Math.max(low, Math.min(high, v));

class Terminal {
  // `box` scrolls: the lines of the past, then one element per row of the screen.
  // `reply` takes what a program asked the terminal itself (where the cursor is).
  constructor(box, rows, cols, reply) {
    Object.assign(this, { box, rows, cols, reply, rowEls: [], decoder: new TextDecoder(), bell: () => {} });
    this.reset();
    this.layout();
  }

  reset() {
    this.calm();
    Object.assign(this, { x: 0, y: 0, wrap: false, saved: null, main: null, autowrap: true, cursorOn: true,
                          last: ' ', gone: [], forget: true });
    this.lines = Array.from({ length: this.rows }, () => this.line());
  }

  // Back to what a shell expects, from whatever a program left behind.
  calm() {
    Object.assign(this, { pen: PLAIN, top: 0, bottom: this.rows - 1, appKeys: false, bracketed: false, insert: false,
                          drawing: [false, false], shift: 0, state: '', args: '' });
  }

  // The look of erased cells: plain, but for the background colour in use.
  rubber() {
    return this.pen.bg ? pen({ bg: this.pen.bg }) : PLAIN;
  }

  // A row: its characters and their pens, and a count of changes, by which `paint`
  // knows what to draw again. The second cell of a wide character holds ''.
  line() {
    return { c: Array(this.cols).fill(' '), p: Array(this.cols).fill(this.rubber()), v: 0 };
  }

  layout() {
    for (const row of this.rowEls) row.remove();
    this.rowEls = this.lines.map(() => this.box.appendChild(document.createElement('div')));
  }

  resize(rows, cols) {
    const screens = [this.lines, this.main || []];
    for (const line of screens.flat()) {
      const had = line.c.length;
      line.c.length = line.p.length = cols;
      if (cols > had) {
        line.c.fill(' ', had);
        line.p.fill(PLAIN, had);
      }
      line.v++;
    }
    this.cols = cols;
    for (const lines of screens) {
      while (lines.length < rows) lines.push(this.line());
      while (lines.length > rows) {
        // Rows go from below the cursor while there are any, then from the top, into the past.
        if (lines !== this.lines || this.y < lines.length - 1) {
          lines.pop();
        } else {
          const line = lines.shift();
          if (!this.main) this.gone.push(line);
          this.y--;
        }
      }
    }
    Object.assign(this, { rows, top: 0, bottom: rows - 1, x: Math.min(this.x, cols - 1), wrap: false });
    this.layout();
    this.later();
  }

  write(bytes) {
    for (const ch of this.decoder.decode(bytes, { stream: true })) this.take(ch);
    this.later();
  }

  // The shell is over: say why, on the main screen, below what is there.
  end(text) {
    this.other(false, true);
    this.calm();
    this.cursorOn = false;
    this.write(new TextEncoder().encode(`${this.x ? '\r\n' : ''}\x1b[2m[${text}]\x1b[m\r\n`));
  }

  take(ch) {
    const state = this.state;
    if (state === 'string') {
      // A window title or the like, up to a bell or ESC \: nothing here shows one.
      if (ch === '\x07') this.state = '';
      else if (ch === '\x1b') this.state = 'esc';
    } else if (ch === '\x18' || ch === '\x1a') {
      this.state = '';
    } else if (ch === '\x1b') {
      this.state = 'esc';
    } else if (ch < ' ') {
      // Also in the middle of a sequence, as on a real terminal.
      this.control(ch);
    } else if (ch === '\x7f') {
      // Nothing.
    } else if (state === '') {
      this.put(ch);
    } else if (state === 'csi') {
      if (ch >= '@' && ch <= '~') {
        this.state = '';
        this.csi(this.args, ch);
      } else {
        this.args += ch;
      }
    } else if (state === 'esc') {
      this.state = '';
      if (ch === '[') Object.assign(this, { state: 'csi', args: '' });
      else if (']P^_X'.includes(ch)) this.state = 'string';
      // Two-character sequences. After ( or ) comes the name of a character set.
      else if ('()*+ #%'.includes(ch)) this.state = ch;
      else if (ch === '7') this.keep();
      else if (ch === '8') this.back();
      else if (ch === 'D') this.feed();
      else if (ch === 'E') Object.assign(this, { x: 0 }).feed();
      else if (ch === 'M') this.y === this.top ? this.shove(this.top, -1) : this.y > 0 && this.y--;
      else if (ch === 'c') this.reset();
    } else {
      this.state = '';
      if (state === '(' || state === ')') this.drawing[state === '(' ? 0 : 1] = ch === '0';
    }
  }

  control(ch) {
    if (ch === '\r') Object.assign(this, { x: 0, wrap: false });
    else if (ch === '\n' || ch === '\v' || ch === '\f') this.feed();
    else if (ch === '\b') Object.assign(this, { x: Math.max(0, this.x - 1), wrap: false });
    else if (ch === '\t') this.x = Math.min(this.cols - 1, (this.x & ~7) + 8);
    else if (ch === '\x07') this.bell();
    else if (ch === '\x0e' || ch === '\x0f') this.shift = ch === '\x0e' ? 1 : 0;
  }

  put(ch) {
    if (this.drawing[this.shift]) ch = DRAWN[ch] || ch;
    const size = ch < '\u0300' ? 1 : JOINED.test(ch) ? 0 : WIDE.test(ch) ? 2 : 1;
    let line = this.lines[this.y];
    if (!size) {
      // An accent joins the character before the cursor.
      const i = this.wrap ? this.x : this.x - 1;
      if (i >= 0) {
        line.c[line.c[i] === '' && i ? i - 1 : i] += ch;
        line.v++;
      }
      return;
    }
    // The cursor stays in the last column after a character there; the line is only
    // broken when another one comes.
    if (this.wrap || this.x + size > this.cols) {
      if (!this.autowrap) return;
      this.x = 0;
      this.feed();
      line = this.lines[this.y];
    }
    const { c, p } = line, x = this.x;
    if (this.insert) {
      c.splice(x, 0, ...Array(size));
      p.splice(x, 0, ...Array(size));
      c.length = p.length = this.cols;
    }
    // Half a wide character does not stay behind.
    if (c[x] === '') c[x - 1] = ' ';
    if (c[x + size] === '') c[x + size] = ' ';
    c[x] = ch;
    p[x] = this.pen;
    if (size === 2) {
      c[x + 1] = '';
      p[x + 1] = this.pen;
    }
    line.v++;
    this.last = ch;
    this.x += size;
    if (this.x >= this.cols) Object.assign(this, { x: this.cols - 1, wrap: this.autowrap });
  }

  feed() {
    this.wrap = false;
    if (this.y === this.bottom) this.shove(this.top, 1, true);
    else if (this.y < this.rows - 1) this.y++;
  }

  // The lines from `from` to the bottom of the scrolling region move up by n, or
  // down for a negative n. With `past`, what leaves the main screen at its top is kept.
  shove(from, n, past) {
    for (let i = Math.min(Math.abs(n), this.rows); i > 0; i--) {
      const [line] = this.lines.splice(n > 0 ? from : this.bottom, 1);
      this.lines.splice(n > 0 ? this.bottom : from, 0, this.line());
      if (past && n > 0 && from === 0 && !this.main) this.gone.push(line);
    }
    // While nothing is drawn (a tab in the background) the past still has an end.
    if (this.gone.length > 2 * KEEP) this.gone = this.gone.slice(-KEEP);
  }

  erase(y, from, to) {
    const line = this.lines[y];
    line.c.fill(' ', from, Math.min(to, this.cols));
    line.p.fill(this.rubber(), from, Math.min(to, this.cols));
    line.v++;
  }

  keep() {
    this.saved = { x: this.x, y: this.y, pen: this.pen, drawing: [...this.drawing], shift: this.shift };
  }

  back() {
    if (!this.saved) return;
    Object.assign(this, this.saved, { drawing: [...this.saved.drawing], wrap: false });
    this.x = Math.min(this.x, this.cols - 1);
    this.y = Math.min(this.y, this.rows - 1);
  }

  // The second screen, which vi and less draw on so that the shell's lines are back
  // when they leave. `whole`: with the cursor kept and the screen cleared (mode 1049).
  other(on, whole) {
    if (on === Boolean(this.main)) return;
    if (on) {
      if (whole) this.keep();
      this.main = this.lines;
      this.lines = this.main.map(() => this.line());
    } else {
      this.lines = this.main;
      this.main = null;
      if (whole) this.back();
    }
    Object.assign(this, { top: 0, bottom: this.rows - 1, wrap: false });
  }

  mode(m, on) {
    if (m === 1) this.appKeys = on;
    else if (m === 7) this.autowrap = on;
    else if (m === 25) this.cursorOn = on;
    else if (m === 2004) this.bracketed = on;
    else if (m === 47 || m === 1047 || m === 1049) this.other(on, m === 1049);
  }

  csi(args, final) {
    const mark = args && '<=>?'.includes(args[0]) ? args[0] : '';
    // Anything else between the numbers and the letter makes it one of the rarer
    // sequences (the cursor's shape, a soft reset), none of them known here.
    if (/[^\d;:]/.test(args.slice(mark.length))) return;
    const n = args.slice(mark.length).replace('::', ':').split(/[;:]/).map(Number);
    if (mark === '?' && (final === 'h' || final === 'l')) n.forEach(m => this.mode(m, final === 'h'));
    // `ESC [ > 4 ; 2 m` is not a colour.
    if (mark) return;
    const { rows, cols, x, y } = this, line = this.lines[y];
    const count = n[0] || 1, some = Math.min(count, cols - x);
    const to = (col, row) => Object.assign(this, { x: clamp(col, 0, cols - 1), y: clamp(row, 0, rows - 1), wrap: false });
    const inside = y >= this.top && y <= this.bottom;
    switch (final) {
      case 'A': to(x, Math.max(y - count, y >= this.top ? this.top : 0)); break;
      case 'B': case 'e': to(x, Math.min(y + count, y <= this.bottom ? this.bottom : rows - 1)); break;
      case 'C': case 'a': to(x + count, y); break;
      case 'D': to(x - count, y); break;
      case 'E': to(0, y + count); break;
      case 'F': to(0, y - count); break;
      case 'G': case '`': to(count - 1, y); break;
      case 'd': to(x, count - 1); break;
      case 'H': case 'f': to((n[1] || 1) - 1, count - 1); break;
      case 'J':
        if (n[0] === 3) {
          Object.assign(this, { gone: [], forget: true });
          break;
        }
        for (let row = 0; row < rows; row++) {
          if (n[0] === 2 || (n[0] === 0 && row > y) || (n[0] === 1 && row < y)) this.erase(row, 0, cols);
        }
        if (n[0] < 2) this.erase(y, n[0] ? 0 : x, n[0] ? x + 1 : cols);
        break;
      case 'K': this.erase(y, n[0] === 0 ? x : 0, n[0] === 1 ? x + 1 : cols); break;
      case 'L': if (inside) this.shove(to(0, y).y, -count); break;
      case 'M': if (inside) this.shove(to(0, y).y, count); break;
      case 'P':
        line.c.splice(x, some);
        line.p.splice(x, some);
        line.c.push(...Array(some).fill(' '));
        line.p.push(...Array(some).fill(this.rubber()));
        line.v++;
        break;
      case '@':
        line.c.splice(x, 0, ...Array(some).fill(' '));
        line.p.splice(x, 0, ...Array(some).fill(this.rubber()));
        line.c.length = line.p.length = cols;
        line.v++;
        break;
      case 'X': this.erase(y, x, x + count); break;
      case 'S': this.shove(this.top, count, true); break;
      case 'T': this.shove(this.top, -count); break;
      case 'b': for (let i = Math.min(count, rows * cols); i > 0; i--) this.put(this.last); break;
      case 'm': this.sgr(n); break;
      case 'r': {
        const top = (n[0] || 1) - 1, bottom = (n[1] || rows) - 1;
        Object.assign(this, top < bottom && bottom < rows ? { top, bottom } : { top: 0, bottom: rows - 1 });
        to(0, 0);
        break;
      }
      case 's': this.keep(); break;
      case 'u': this.back(); break;
      // What a program asks: is the terminal well, where is the cursor, what kind is it (a VT102).
      case 'n': if (n[0] === 5 || n[0] === 6) this.reply(n[0] === 5 ? '\x1b[0n' : `\x1b[${y + 1};${x + 1}R`); break;
      case 'c': this.reply('\x1b[?6c'); break;
      case 'h': case 'l': if (n[0] === 4) this.insert = final === 'h'; break;
    }
  }

  sgr(n) {
    let look = { ...this.pen };
    for (let i = 0; i < n.length; i++) {
      const v = n[i];
      if (v === 0) look = {};
      else if (v === 1) look.bold = true;
      else if (v === 2) look.dim = true;
      else if (v === 3) look.italic = true;
      else if (v === 4) look.under = true;
      else if (v === 7) look.inverse = true;
      else if (v === 22) look.bold = look.dim = false;
      else if (v === 23) look.italic = false;
      else if (v === 24) look.under = false;
      else if (v === 27) look.inverse = false;
      else if (v >= 30 && v <= 37) look.fg = COLORS[v - 30];
      else if (v >= 40 && v <= 47) look.bg = COLORS[v - 40];
      else if (v >= 90 && v <= 97) look.fg = COLORS[v - 82];
      else if (v >= 100 && v <= 107) look.bg = COLORS[v - 92];
      else if (v === 39) look.fg = '';
      else if (v === 49) look.bg = '';
      else if (v === 38 || v === 48) {
        // One of the 256, or red, green and blue.
        const which = v === 38 ? 'fg' : 'bg';
        if (n[i + 1] === 5) look[which] = color(n[i + 2] || 0);
        else if (n[i + 1] === 2) look[which] = [2, 3, 4].map(k => n[i + k] & 255);
        i += n[i + 1] === 5 ? 2 : 4;
      }
    }
    this.pen = pen(look);
  }

  later() {
    this.waiting ||= requestAnimationFrame(() => {
      this.waiting = 0;
      this.paint();
    });
  }

  paint() {
    const box = this.box, first = this.rowEls[0];
    // Follows what is printed, unless someone scrolled up to read.
    const follow = box.scrollTop + box.clientHeight > box.scrollHeight - 4;
    if (this.forget) while (box.firstChild !== first) box.firstChild.remove();
    for (const line of this.gone) this.draw(box.insertBefore(document.createElement('div'), first), line, -1);
    Object.assign(this, { gone: [], forget: false });
    for (let extra = box.children.length - this.rows - KEEP; extra > 0; extra--) box.firstChild.remove();
    this.rowEls.forEach((row, y) => {
      const line = this.lines[y], at = this.cursorOn && y === this.y ? this.x : -1;
      if (row.line === line && row.v === line.v && row.at === at) return;
      this.draw(row, line, at);
      Object.assign(row, { line, v: line.v, at });
    });
    if (follow) box.scrollTop = box.scrollHeight;
  }

  // One row as text and, where the look changes, spans. `at`: the cursor's column, or -1.
  draw(row, line, at) {
    const { c, p } = line, parts = [];
    // The blank end of a line is not drawn: nothing to see, and nothing to copy.
    let end = c.length;
    while (end > at + 1 && c[end - 1] === ' ' && p[end - 1] === PLAIN) end--;
    const add = (text, look, kind) => {
      if (!text) return;
      if (look === PLAIN && !kind) {
        parts.push(text);
        return;
      }
      const span = document.createElement('span');
      span.textContent = text;
      span.style.cssText = look.css;
      span.className = kind;
      parts.push(span);
    };
    let run = '', look = PLAIN;
    for (let i = 0; i < end; i++) {
      // The cursor and a wide character each get an element of their own.
      const kind = (i === at ? 'cursor ' : '') + (c[i + 1] === '' ? 'wide' : '');
      if (kind || p[i] !== look) {
        add(run, look, '');
        run = '';
        look = p[i];
      }
      if (kind) add(c[i] || ' ', look, kind);
      else run += c[i];
    }
    add(run, look, '');
    row.replaceChildren(...parts);
  }

  // What a key types, as xterm would; undefined for a key that types text, which
  // comes through the text field instead (so that dead keys and input methods work).
  key(e) {
    const { key, code } = e, mod = (e.shiftKey ? 1 : 0) + (e.altKey ? 2 : 0) + (e.ctrlKey ? 4 : 0);
    if (e.metaKey || e.getModifierState('AltGraph')) return undefined;
    if (key === 'Tab' && e.shiftKey) return '\x1b[Z';
    const plain = { Enter: '\r', Backspace: '\x7f', Tab: '\t', Escape: '\x1b' }[key];
    if (plain) return (e.altKey ? '\x1b' : '') + plain;
    const move = { ArrowUp: 'A', ArrowDown: 'B', ArrowRight: 'C', ArrowLeft: 'D', Home: 'H', End: 'F',
                   F1: 'P', F2: 'Q', F3: 'R', F4: 'S' }[key];
    // A program that takes over the screen asks for the arrows in another form.
    if (move) return mod ? `\x1b[1;${mod + 1}${move}` : (this.appKeys || key[0] === 'F' ? '\x1bO' : '\x1b[') + move;
    const edit = { Insert: 2, Delete: 3, PageUp: 5, PageDown: 6, F5: 15, F6: 17, F7: 18, F8: 19, F9: 20, F10: 21,
                   F11: 23, F12: 24 }[key];
    if (edit) return `\x1b[${edit}${mod ? ';' + (mod + 1) : ''}~`;
    if (e.ctrlKey) {
      // A letter by its place on the keyboard: Ctrl+C is that key in any layout.
      const ch = /^Key[A-Z]$/.test(code) ? code[3] : key.length === 1 ? key.toUpperCase() : '';
      const made = ch === ' ' ? '\0' : ch === '?' ? '\x7f' : ch >= '@' && ch <= '_' ? String.fromCharCode(ch.charCodeAt(0) - 64) : '';
      return made ? (e.altKey ? '\x1b' : '') + made : undefined;
    }
    return e.altKey && key.length === 1 ? '\x1b' + key : undefined;
  }
}

const STYLE = `
  /* The device moves up to make room for the terminal. */
  body.f1term { padding-bottom: var(--f1term); }
  body.f1term #photo { max-height: calc(92vh - 48px - var(--f1term)); }
  #f1term { position: fixed; left: 0; right: 0; bottom: 0; z-index: 8; background: rgb(${BG});
            border-top: 1px solid #2A2F37; font: 13px system-ui, sans-serif; color: #8A9099; }
  body.f1open #f1term { right: 300px; }
  #f1term.bell { border-top-color: #FF8200; }
  #f1term .head { display: flex; align-items: center; gap: 12px; height: 30px; padding: 0 10px; background: #1A1E24; }
  #f1term .head b { color: #fff; font-weight: 600; white-space: nowrap; }
  #f1term .head span { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  #f1term .head button { font: inherit; color: #FF8200; background: none; border: 1px solid #FF8200; border-radius: 6px;
                         padding: 2px 10px; cursor: pointer; }
  #f1term .head button:hover { background: rgba(255, 130, 0, .12); }
  /* No padding above and below: scrolled to its end it would show a strip of the line before the screen. */
  #f1term .rows { margin: 4px 0; padding: 0 8px; overflow: hidden scroll; outline: none; cursor: text; white-space: pre;
                  font: 13px/${LINE}px ui-monospace, 'DejaVu Sans Mono', 'Liberation Mono', Menlo, Consolas, monospace;
                  font-variant-ligatures: none; color: rgb(${FG}); scrollbar-color: #3A404A transparent; }
  #f1term .rows div { height: ${LINE}px; }
  /* As high as the row: a coloured ground would leave a dark line between two rows. */
  #f1term .rows span { display: inline-block; height: 100%; vertical-align: top; }
  #f1term .rows .wide { width: 2ch; }
  /* The cursor: a block while the terminal has the keyboard, a frame while it has not. */
  #f1term .rows .cursor { outline: 1px solid #8A9099; outline-offset: -1px; }
  #f1term:focus-within .rows .cursor { color: rgb(${BG}) !important; background: rgb(${FG}) !important; outline: 0; }
  /* Takes what is typed and pasted; not for looking at. */
  #f1term textarea { position: absolute; left: 0; bottom: 0; width: 1px; height: 1px; padding: 0; border: 0;
                     opacity: 0; resize: none; }
`;

// Opens the terminal of the laptop in `laptop` ('eth1' or 'usb') at the bottom of the
// page. `closed` is called when it is gone. Returns its `close`.
export function openTerminal(laptop, title, closed) {
  if (!document.getElementById('f1termstyle')) {
    document.head.append(Object.assign(document.createElement('style'), { id: 'f1termstyle', textContent: STYLE }));
  }
  const make = (tag, props, ...kids) => {
    const e = Object.assign(document.createElement(tag), props);
    e.append(...kids);
    return e;
  };
  const shut = make('button', { type: 'button', textContent: 'Close' });
  const box = make('div', { className: 'rows', tabIndex: -1 });
  const field = make('textarea', { ariaLabel: `Terminal: ${title}`, autocapitalize: 'off', spellcheck: false });
  const dock = make('div', { id: 'f1term' },
                    make('div', { className: 'head' }, make('b', { textContent: title }),
                         make('span', { textContent: 'Ctrl+Shift+C copies what is selected, Ctrl+Shift+V pastes' }), shut),
                    box, field);
  document.body.append(dock);
  document.body.classList.add('f1term');
  const probe = box.appendChild(make('span', { textContent: 'M'.repeat(20) }));
  const cell = probe.getBoundingClientRect().width / 20;
  probe.remove();

  const encoder = new TextEncoder();
  let ws = null;
  let live = false;
  const type = text => {
    if (!live) return;
    // In pieces: the proxy takes no message of more than a megabyte, and a paste can be long.
    const bytes = encoder.encode(text);
    for (let i = 0; i < bytes.length; i += 65536) ws.send(bytes.subarray(i, i + 65536));
    box.scrollTop = box.scrollHeight;
  };
  let term = null;
  // The terminal takes two fifths of the window's height and the width beside the controls.
  const fit = () => {
    const rows = clamp(Math.floor(innerHeight * 0.4 / LINE), 6, 50);
    const cols = clamp(Math.floor((box.clientWidth - 16) / cell), 20, 400);
    if (term && rows === term.rows && cols === term.cols) return;
    box.style.height = rows * LINE + 'px';
    document.body.style.setProperty('--f1term', dock.offsetHeight + 'px');
    if (!term) {
      term = new Terminal(box, rows, cols, type);
      term.bell = () => {
        dock.classList.add('bell');
        setTimeout(() => dock.classList.remove('bell'), 150);
      };
      return;
    }
    term.resize(rows, cols);
    if (live) ws.send(JSON.stringify([rows, cols]));
  };
  fit();
  // The window changed, or the column of controls was folded away.
  const watch = new ResizeObserver(fit);
  watch.observe(dock);
  addEventListener('resize', fit);

  const connect = () => {
    const url = new URL(`f1emu/term?laptop=${laptop}&rows=${term.rows}&cols=${term.cols}`, location.href);
    const mine = ws = new WebSocket(url.href.replace(/^http/, 'ws'));
    ws.binaryType = 'arraybuffer';
    ws.onopen = () => {
      live = true;
      term.cursorOn = true;
    };
    ws.onmessage = e => term.write(new Uint8Array(e.data));
    ws.onclose = e => {
      if (ws !== mine) return;
      live = false;
      // 4000: the laptop is not there, see `LaptopShell.ended` in f1emu.
      term.end((e.reason || 'The emulator hung up.') + (e.code === 4000 ? '' : ' Enter starts a new shell.'));
    };
  };
  connect();

  // Closing the tab by mistake is easy here: Ctrl+W deletes a word in a shell, and the
  // browser keeps that key for itself. It asks first while a shell runs.
  const stay = e => { if (live) e.preventDefault(); };
  addEventListener('beforeunload', stay);
  const close = () => {
    watch.disconnect();
    removeEventListener('resize', fit);
    removeEventListener('beforeunload', stay);
    const old = ws;
    ws = null;
    old.close();
    dock.remove();
    document.body.classList.remove('f1term');
    closed();
  };
  shut.addEventListener('click', close);

  // The page takes plain keys as presses of the device's buttons. Typing here is not that.
  for (const kind of ['keydown', 'keyup']) dock.addEventListener(kind, e => e.stopPropagation());
  const pressed = e => {
    if (e.isComposing) return;
    const paste = e.key === 'Insert' ? e.shiftKey : e.ctrlKey && e.shiftKey && e.code === 'KeyV';
    if (e.ctrlKey && e.shiftKey && e.code === 'KeyC') {
      // The browser would open its inspector.
      e.preventDefault();
      navigator.clipboard?.writeText(String(getSelection()));
    } else if (paste) {
      // The browser pastes into the field, and `typed` passes it on.
      field.focus();
    } else if (e.key === 'Insert' && e.ctrlKey) {
      // The browser copies.
    } else if (e.shiftKey && (e.key === 'PageUp' || e.key === 'PageDown')) {
      e.preventDefault();
      box.scrollBy(0, (e.key === 'PageUp' ? -1 : 1) * (box.clientHeight - LINE));
    } else if (!live) {
      // The shell is over; what is typed goes nowhere (`type`).
      if (e.key === 'Enter' && ws.readyState === WebSocket.CLOSED) connect();
    } else {
      const text = term.key(e);
      if (text !== undefined) {
        e.preventDefault();
        type(text);
      } else if (!e.ctrlKey && !e.metaKey && e.key.length === 1) {
        // Text, after something in the terminal was selected: the field takes it from here.
        field.focus();
      }
    }
  };
  box.addEventListener('keydown', pressed);
  field.addEventListener('keydown', pressed);
  // A click gives the terminal the keyboard, unless it selected something to copy.
  box.addEventListener('mouseup', () => { if (getSelection().isCollapsed) field.focus(); });
  const typed = pasted => {
    const text = field.value.replace(/\r?\n/g, '\r');
    field.value = '';
    // Told that it is pasted, a shell does not run it line by line.
    if (text) type(pasted && term.bracketed ? `\x1b[200~${text}\x1b[201~` : text);
  };
  // Text being put together by an input method arrives once it is finished.
  field.addEventListener('input', e => { if (!e.isComposing) typed(e.inputType === 'insertFromPaste'); });
  field.addEventListener('compositionend', () => typed(false));
  field.focus();
  return close;
}
