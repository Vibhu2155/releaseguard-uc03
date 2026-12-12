'use strict';

/**
 * CampusEvents browser client.
 *
 * Plain ES2019+ with no build step and no framework. All event data comes from
 * the backend APIs, and every dynamic string is written with textContent so
 * untrusted values can never be parsed as markup.
 */

(function main() {
  const ENDPOINTS = {
    events: '/api/events',
    version: '/version',
    health: '/health'
  };

  const MONTHS_SHORT = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const WEEKDAYS_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  const state = {
    events: [],
    categories: [],
    category: 'all',
    sort: 'date-asc',
    release: null
  };

  /** Cached DOM references (the script is deferred, so the DOM is ready). */
  const dom = {
    nav: document.getElementById('primary-nav'),
    navToggle: document.getElementById('nav-toggle'),
    healthPill: document.getElementById('health-pill'),
    healthLabel: document.getElementById('health-label'),
    releaseBadge: document.getElementById('release-badge'),
    releaseBadgeText: document.getElementById('release-badge-text'),
    heroRelease: document.getElementById('hero-release'),
    heroAnnounceRelease: document.getElementById('hero-announce-release'),
    footerRelease: document.getElementById('footer-release'),
    dialogRelease: document.getElementById('dialog-release'),
    statEvents: document.getElementById('stat-events'),
    statCategories: document.getElementById('stat-categories'),
    statNext: document.getElementById('stat-next'),
    filters: document.getElementById('category-filters'),
    resultCount: document.getElementById('result-count'),
    sortSelect: document.getElementById('sort-select'),
    grid: document.getElementById('event-grid'),
    error: document.getElementById('error-state'),
    errorMessage: document.getElementById('error-message'),
    retry: document.getElementById('retry-button'),
    empty: document.getElementById('empty-state'),
    resetFilters: document.getElementById('reset-filters'),
    dialog: document.getElementById('event-dialog'),
    dialogClose: document.getElementById('dialog-close'),
    dialogDone: document.getElementById('dialog-done'),
    dialogCategory: document.getElementById('dialog-category'),
    dialogTitle: document.getElementById('dialog-title'),
    dialogSummary: document.getElementById('dialog-summary'),
    dialogDate: document.getElementById('dialog-date'),
    dialogTime: document.getElementById('dialog-time'),
    dialogVenue: document.getElementById('dialog-venue'),
    dialogOrganizer: document.getElementById('dialog-organizer'),
    dialogDescription: document.getElementById('dialog-description'),
    dialogHighlights: document.getElementById('dialog-highlights'),
    dialogSeats: document.getElementById('dialog-seats')
  };

  let lastDialogTrigger = null;

  /* ------------------------------------------------------------- helpers */

  /**
   * Creates an element with an optional class name.
   * @param {string} tag
   * @param {string} [className]
   * @returns {HTMLElement}
   */
  function createEl(tag, className) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    return node;
  }

  /**
   * Clones a locally defined SVG icon template.
   * @param {string} templateId
   * @returns {SVGElement|null}
   */
  function iconFromTemplate(templateId) {
    const template = document.getElementById(templateId);
    if (!template) return null;
    return template.content.firstElementChild.cloneNode(true);
  }

  /**
   * Splits an ISO calendar date without going through Date parsing, so the
   * rendered day never shifts with the browser time zone.
   * @param {string} isoDate
   */
  function dateParts(isoDate) {
    const [year, month, day] = isoDate.split('-').map(Number);
    return {
      year,
      month,
      day,
      weekday: WEEKDAYS_SHORT[new Date(Date.UTC(year, month - 1, day)).getUTCDay()]
    };
  }

  function formatLongDate(isoDate) {
    const parts = dateParts(isoDate);
    return `${parts.weekday}, ${parts.day} ${MONTHS_SHORT[parts.month - 1]} ${parts.year}`;
  }

  function formatShortDate(isoDate) {
    const parts = dateParts(isoDate);
    return `${parts.day} ${MONTHS_SHORT[parts.month - 1]}`;
  }

  function categoryName(slug) {
    const match = state.categories.find((category) => category.slug === slug);
    return match ? match.name : slug;
  }

  function pluralise(count, singular, plural) {
    return count === 1 ? singular : plural;
  }

  /* ---------------------------------------------------------------- data */

  function normaliseEvents(payload) {
    if (!payload || !Array.isArray(payload.events)) return [];

    return payload.events.filter(
      (event) =>
        event &&
        typeof event.id === 'string' &&
        typeof event.title === 'string' &&
        typeof event.date === 'string'
    );
  }

  /**
   * Falls back to the categories present in the payload when the API does not
   * send a catalogue (keeps the UI usable across small API changes).
   */
  function deriveCategories(events) {
    const seen = new Map();
    for (const event of events) {
      if (!seen.has(event.category)) {
        seen.set(event.category, { slug: event.category, name: event.category });
      }
    }
    return [...seen.values()];
  }

  function visibleEvents() {
    const filtered =
      state.category === 'all'
        ? [...state.events]
        : state.events.filter((event) => event.category === state.category);

    filtered.sort((a, b) => {
      if (state.sort === 'title-asc') return a.title.localeCompare(b.title);
      if (state.sort === 'date-desc') {
        return (b.date + b.startTime).localeCompare(a.date + a.startTime);
      }
      return (a.date + a.startTime).localeCompare(b.date + b.startTime);
    });

    return filtered;
  }

  /* -------------------------------------------------------------- render */

  function renderSkeletons() {
    dom.grid.textContent = '';
    dom.grid.setAttribute('aria-busy', 'true');

    for (let index = 0; index < 6; index += 1) {
      const card = createEl('div', 'skeleton-card');
      card.setAttribute('aria-hidden', 'true');
      card.append(
        createEl('div', 'skeleton-line skeleton-line--sm'),
        createEl('div', 'skeleton-line skeleton-line--lg'),
        createEl('div', 'skeleton-line'),
        createEl('div', 'skeleton-line skeleton-line--md'),
        createEl('div', 'skeleton-line')
      );
      dom.grid.appendChild(card);
    }
  }

  function buildFilterChip(slug, label, count) {
    const chip = createEl('button', 'filter-chip');
    chip.type = 'button';
    chip.dataset.filter = slug;
    chip.dataset.category = slug === 'all' ? '' : slug;
    chip.setAttribute('aria-pressed', String(state.category === slug));

    const dot = createEl('span', 'filter-chip__dot');
    dot.setAttribute('aria-hidden', 'true');

    const text = document.createTextNode(label);

    const badge = createEl('span', 'filter-chip__count');
    badge.textContent = String(count);

    chip.append(dot, text, badge);
    chip.addEventListener('click', () => setCategory(slug));

    return chip;
  }

  function renderFilters() {
    dom.filters.textContent = '';
    dom.filters.appendChild(buildFilterChip('all', 'All events', state.events.length));

    for (const category of state.categories) {
      const count = state.events.filter((event) => event.category === category.slug).length;
      dom.filters.appendChild(buildFilterChip(category.slug, category.name, count));
    }
  }

  function syncFilterChips() {
    for (const chip of dom.filters.querySelectorAll('.filter-chip')) {
      chip.setAttribute('aria-pressed', String(chip.dataset.filter === state.category));
    }
  }

  function buildMetaItem(templateId, text) {
    const item = createEl('li', 'event-meta__item');
    const icon = iconFromTemplate(templateId);
    if (icon) item.appendChild(icon);

    const label = createEl('span');
    label.textContent = text;
    item.appendChild(label);

    return item;
  }

  function buildCard(event) {
    const card = createEl('article', 'event-card');
    card.dataset.category = event.category;

    const top = createEl('div', 'event-card__top');

    const chip = createEl('span', 'chip');
    chip.dataset.category = event.category;
    chip.textContent = categoryName(event.category);

    const parts = dateParts(event.date);
    const dateTile = createEl('span', 'date-tile');
    const day = createEl('span', 'date-tile__day');
    day.textContent = String(parts.day);
    const month = createEl('span', 'date-tile__month');
    month.textContent = MONTHS_SHORT[parts.month - 1];
    dateTile.append(day, month);

    top.append(chip, dateTile);

    const title = createEl('h3', 'event-card__title');
    title.textContent = event.title;

    const summary = createEl('p', 'event-card__summary');
    summary.textContent = event.summary;

    const meta = createEl('ul', 'event-meta');
    meta.append(
      buildMetaItem('tpl-icon-calendar', formatLongDate(event.date)),
      buildMetaItem('tpl-icon-clock', `${event.startTime} – ${event.endTime}`),
      buildMetaItem('tpl-icon-pin', event.venue)
    );

    const foot = createEl('div', 'event-card__foot');

    const seats = createEl('div', 'seats');
    const seatsLabel = createEl('span', 'seats__label');
    seatsLabel.textContent = `${event.seatsLeft} of ${event.capacity} seats left`;

    const bookedPercent = Math.max(
      0,
      Math.min(100, Math.round(((event.capacity - event.seatsLeft) / event.capacity) * 100))
    );
    const bar = document.createElement('progress');
    bar.className = 'seats__bar';
    bar.max = 100;
    bar.value = bookedPercent;
    bar.setAttribute('aria-label', `${bookedPercent}% of seats booked for ${event.title}`);

    seats.append(seatsLabel, bar);

    const button = createEl('button', 'btn btn--outline event-card__cta');
    button.type = 'button';
    button.textContent = 'View details';
    button.addEventListener('click', () => openEventDialog(event.id, button));

    foot.append(seats, button);

    card.append(top, title, summary, meta, foot);
    return card;
  }

  function renderGrid() {
    const events = visibleEvents();
    const total = state.events.length;

    dom.grid.textContent = '';
    dom.grid.setAttribute('aria-busy', 'false');
    dom.error.hidden = true;

    for (const event of events) {
      dom.grid.appendChild(buildCard(event));
    }

    dom.empty.hidden = events.length > 0;

    if (state.category === 'all') {
      dom.resultCount.textContent = `Showing all ${total} ${pluralise(total, 'event', 'events')}`;
    } else {
      const name = categoryName(state.category);
      dom.resultCount.textContent = `Showing ${events.length} of ${total} events in ${name}`;
    }
  }

  function renderStats() {
    dom.statEvents.textContent = String(state.events.length);
    dom.statCategories.textContent = String(state.categories.length);

    // "Next up" always reflects the soonest event, independent of the sort order.
    const next = [...state.events].sort((a, b) =>
      (a.date + a.startTime).localeCompare(b.date + b.startTime)
    )[0];

    dom.statNext.textContent = next ? formatShortDate(next.date) : '—';
  }

  /* -------------------------------------------------------------- dialog */

  function openEventDialog(eventId, trigger) {
    const event = state.events.find((item) => item.id === eventId);
    if (!event) return;

    lastDialogTrigger = trigger || null;

    dom.dialogCategory.textContent = categoryName(event.category);
    dom.dialogCategory.dataset.category = event.category;
    dom.dialogTitle.textContent = event.title;
    dom.dialogSummary.textContent = event.summary;
    dom.dialogDate.textContent = formatLongDate(event.date);
    dom.dialogTime.textContent = `${event.startTime} – ${event.endTime}`;
    dom.dialogVenue.textContent = event.venue;
    dom.dialogOrganizer.textContent = event.organizer;
    dom.dialogDescription.textContent = event.description;

    dom.dialogHighlights.textContent = '';
    for (const highlight of Array.isArray(event.highlights) ? event.highlights : []) {
      const item = createEl('li');
      item.textContent = highlight;
      dom.dialogHighlights.appendChild(item);
    }

    dom.dialogSeats.textContent = `${event.seatsLeft} of ${event.capacity} seats still available`;
    dom.dialogRelease.textContent = state.release ? `v${state.release}` : 'unknown';

    if (typeof dom.dialog.showModal === 'function') {
      dom.dialog.showModal();
    } else {
      dom.dialog.setAttribute('open', '');
    }

    dom.dialogClose.focus();
  }

  function closeEventDialog() {
    if (typeof dom.dialog.close === 'function' && dom.dialog.open) {
      dom.dialog.close();
    } else {
      dom.dialog.removeAttribute('open');
    }

    if (lastDialogTrigger && typeof lastDialogTrigger.focus === 'function') {
      lastDialogTrigger.focus();
    }
  }

  function setCategory(slug) {
    state.category = slug;
    syncFilterChips();
    renderGrid();
    renderStats();
  }

  /* ---------------------------------------------------------------- boot */

  async function loadReleaseInfo() {
    try {
      const response = await fetch(ENDPOINTS.version, {
        headers: { Accept: 'application/json' },
        cache: 'no-store'
      });

      if (!response.ok) throw new Error(`HTTP ${response.status}`);

      const data = await response.json();
      if (!data || typeof data.version !== 'string') throw new Error('Malformed version payload');

      state.release = data.version;
      const label = `v${data.version}`;

      dom.releaseBadgeText.textContent = label;
      dom.heroRelease.textContent = label;
      dom.heroAnnounceRelease.textContent = label;
      dom.footerRelease.textContent = label;
      dom.dialogRelease.textContent = label;

      if (dom.releaseBadge) {
        dom.releaseBadge.title = `${data.application || 'CampusEvents'} release ${data.version}`;
      }
    } catch (error) {
      // The badge stays as a placeholder: never invent a release number.
      dom.releaseBadgeText.textContent = 'v—';
      console.warn('[CampusEvents] release version unavailable:', error.message);
    }
  }

  async function loadHealth() {
    try {
      const response = await fetch(ENDPOINTS.health, { cache: 'no-store' });
      const data = await response.json();

      if (!response.ok || !data || data.status !== 'healthy') {
        throw new Error('unhealthy');
      }

      dom.healthPill.dataset.state = 'healthy';
      dom.healthLabel.textContent = 'API healthy';
      dom.healthPill.title = `Health endpoint reported ${data.status} for release ${data.version || 'unknown'}`;
    } catch {
      dom.healthPill.dataset.state = 'down';
      dom.healthLabel.textContent = 'API unavailable';
    }
  }

  async function loadEvents() {
    dom.error.hidden = true;
    renderSkeletons();

    try {
      const response = await fetch(ENDPOINTS.events, {
        headers: { Accept: 'application/json' },
        cache: 'no-store'
      });

      if (!response.ok) throw new Error(`HTTP ${response.status}`);

      const payload = await response.json();
      const events = normaliseEvents(payload);

      state.events = events;
      state.categories = Array.isArray(payload.categories) && payload.categories.length
        ? payload.categories
        : deriveCategories(events);

      if (state.category !== 'all' && !state.categories.some((item) => item.slug === state.category)) {
        state.category = 'all';
      }

      renderFilters();
      renderGrid();
      renderStats();
    } catch (error) {
      dom.grid.textContent = '';
      dom.grid.setAttribute('aria-busy', 'false');
      dom.empty.hidden = true;
      dom.error.hidden = false;
      dom.errorMessage.textContent =
        'The CampusEvents API did not respond. Check that the server is running and try again.';
      dom.resultCount.textContent = 'Events unavailable';
      console.warn('[CampusEvents] events unavailable:', error.message);
    }
  }

  function wireNavigation() {
    if (!dom.navToggle || !dom.nav) return;

    dom.navToggle.addEventListener('click', () => {
      const isOpen = dom.navToggle.getAttribute('aria-expanded') === 'true';
      dom.navToggle.setAttribute('aria-expanded', String(!isOpen));
      dom.nav.classList.toggle('is-open', !isOpen);
    });

    dom.nav.addEventListener('click', (event) => {
      if (event.target.closest('a')) {
        dom.navToggle.setAttribute('aria-expanded', 'false');
        dom.nav.classList.remove('is-open');
      }
    });

    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape' && dom.nav.classList.contains('is-open')) {
        dom.navToggle.setAttribute('aria-expanded', 'false');
        dom.nav.classList.remove('is-open');
        dom.navToggle.focus();
      }
    });
  }

  function wireDialog() {
    dom.dialogClose.addEventListener('click', closeEventDialog);
    dom.dialogDone.addEventListener('click', closeEventDialog);

    dom.dialog.addEventListener('click', (event) => {
      // A click on the dialog element itself (not its content) is a backdrop click.
      if (event.target === dom.dialog) closeEventDialog();
    });

    dom.dialog.addEventListener('close', () => {
      if (lastDialogTrigger && typeof lastDialogTrigger.focus === 'function') {
        lastDialogTrigger.focus();
      }
    });
  }

  function wireControls() {
    dom.sortSelect.addEventListener('change', (event) => {
      state.sort = event.target.value;
      renderGrid();
      renderStats();
    });

    dom.retry.addEventListener('click', () => {
      loadEvents();
    });

    dom.resetFilters.addEventListener('click', () => {
      setCategory('all');
      const active = dom.filters.querySelector('.filter-chip[data-filter="all"]');
      if (active) active.focus();
    });
  }

  wireNavigation();
  wireDialog();
  wireControls();

  loadReleaseInfo();
  loadHealth();
  loadEvents();
})();
