'use strict';

/**
 * CampusEvents sample dataset.
 *
 * The portal is intentionally stateless: events are read-only reference data that
 * ships with the release. Nothing is written to disk or to an instance-local
 * store, so any Auto Scaling Group instance can serve any request (a hard
 * requirement for blue-green deployments behind an ALB).
 *
 * Version 2 will replace this module with a data source layer (search index and
 * registrations) without changing the HTTP contract of /api/events.
 */

/** Category catalogue: the single source of truth for filters and validation. */
const CATEGORIES = Object.freeze([
  Object.freeze({ slug: 'technical', name: 'Technical' }),
  Object.freeze({ slug: 'cultural', name: 'Cultural' }),
  Object.freeze({ slug: 'workshop', name: 'Workshop' }),
  Object.freeze({ slug: 'business', name: 'Business' }),
  Object.freeze({ slug: 'sports', name: 'Sports' })
]);

/** @type {ReadonlyArray<Readonly<object>>} Fictional events for the Spring 2027 semester. */
const EVENTS = Object.freeze([
  Object.freeze({
    id: 'tech-fest-2027',
    title: 'Tech Fest 2027',
    category: 'technical',
    date: '2027-01-24',
    startTime: '09:00',
    endTime: '18:00',
    venue: 'Main Auditorium, Block A',
    summary:
      'A full day of student-built robots, AI demos and hardware showcases from every engineering department.',
    description:
      'Tech Fest is the flagship technology showcase of the semester. Over forty student teams present working prototypes, from autonomous rovers to generative-AI study tools. The day closes with a keynote from the alumni chapter and an open Q&A for first-year students who want to join a lab.',
    organizer: 'Computer Science Society',
    capacity: 900,
    seatsLeft: 212,
    highlights: [
      'Forty student project stalls across three halls',
      'Live robotics arena with hourly demo rounds',
      'Alumni keynote and open lab recruitment desk'
    ],
    tags: ['Robotics', 'AI', 'Showcase']
  }),
  Object.freeze({
    id: 'codestorm-hackathon-2027',
    title: 'CodeStorm Hackathon',
    category: 'technical',
    date: '2027-02-07',
    startTime: '08:30',
    endTime: '20:30',
    venue: 'Innovation Lab, Block C',
    summary:
      'A 12-hour team sprint to ship a working prototype for a campus problem, judged on demo quality and code clarity.',
    description:
      'Teams of two to four pick one of six published problem statements and build a working prototype in twelve hours. Mentors from the senior batch float between tables for code review, and every team presents a three-minute demo. Laptops and power strips are provided; bring your own team.',
    organizer: 'Department of Computer Engineering',
    capacity: 240,
    seatsLeft: 38,
    highlights: [
      'Six problem statements released at kickoff',
      'Mentor code-review rounds every three hours',
      'Three-minute demo judging with a live leaderboard'
    ],
    tags: ['Hackathon', 'Team', 'Prototype']
  }),
  Object.freeze({
    id: 'rhythm-cultural-fest-2027',
    title: 'Rhythm Cultural Fest',
    category: 'cultural',
    date: '2027-02-20',
    startTime: '16:00',
    endTime: '22:00',
    venue: 'Open Air Amphitheatre',
    summary:
      'Music, dance and drama performances from twelve student clubs, closing with an outdoor concert under the lights.',
    description:
      'Rhythm is the biggest evening of the cultural calendar. Twelve registered clubs perform across two stages, with a street-food row and an art wall running alongside. The night ends with the campus band playing a full set in the amphitheatre.',
    organizer: 'Cultural Committee',
    capacity: 1500,
    seatsLeft: 604,
    highlights: [
      'Two stages running in parallel from 16:00',
      'Twelve club performances and a group finale',
      'Street-food row and open art wall'
    ],
    tags: ['Music', 'Dance', 'Concert']
  }),
  Object.freeze({
    id: 'fullstack-workshop-2027',
    title: 'Full-Stack Coding Workshop',
    category: 'workshop',
    date: '2027-01-31',
    startTime: '10:00',
    endTime: '16:00',
    venue: 'Seminar Hall 2, Academic Block',
    summary:
      'Hands-on session building and deploying a small web app, covering HTTP fundamentals, APIs and CI checks.',
    description:
      'A beginner-friendly, hands-on workshop that walks through building a small web application from an empty folder to a running server. Topics include HTTP fundamentals, REST endpoint design, automated tests and a first continuous-integration workflow. Bring a laptop with Node.js installed; no prior backend experience is required.',
    organizer: 'Coding Club',
    capacity: 120,
    seatsLeft: 16,
    highlights: [
      'Guided build of a working API and page',
      'Automated test and CI walkthrough',
      'Take-home starter repository for every attendee'
    ],
    tags: ['Node.js', 'Beginner', 'Hands-on']
  }),
  Object.freeze({
    id: 'design-thinking-bootcamp-2027',
    title: 'Design Thinking Bootcamp',
    category: 'workshop',
    date: '2027-04-10',
    startTime: '11:00',
    endTime: '17:00',
    venue: 'Design Studio, Block D',
    summary:
      'A rapid prototyping bootcamp: interview users, sketch ideas and test a paper prototype in a single afternoon.',
    description:
      'Run by the campus design collective, this bootcamp takes small teams through the full design cycle in one afternoon. Participants interview real users on campus, sketch solutions, then test paper prototypes with a second group. Materials are provided and every team leaves with a photographed prototype set.',
    organizer: 'Campus Design Collective',
    capacity: 80,
    seatsLeft: 27,
    highlights: [
      'Guided user-interview practice',
      'Paper prototyping with provided materials',
      'Peer critique session with design mentors'
    ],
    tags: ['UX', 'Prototyping', 'Beginner']
  }),
  Object.freeze({
    id: 'startup-sprint-summit-2027',
    title: 'Startup Sprint Summit',
    category: 'business',
    date: '2027-03-06',
    startTime: '09:30',
    endTime: '17:30',
    venue: 'University Convention Centre',
    summary:
      'Founder talks, a pitch clinic and a networking floor for students building their first venture.',
    description:
      'The summit brings together student founders, alumni entrepreneurs and the campus incubation cell. The morning is a set of short founder talks on early-stage mistakes; the afternoon is a pitch clinic where teams rehearse a five-minute pitch in front of a panel of mentors. The networking floor stays open until close.',
    organizer: 'Entrepreneurship Cell',
    capacity: 400,
    seatsLeft: 118,
    highlights: [
      'Six short founder talks in the morning',
      'Pitch clinic with structured mentor feedback',
      'Incubation desk for first-time applicants'
    ],
    tags: ['Startup', 'Pitch', 'Networking']
  }),
  Object.freeze({
    id: 'annual-sports-meet-2027',
    title: 'Annual Sports Meet',
    category: 'sports',
    date: '2027-03-13',
    startTime: '07:00',
    endTime: '18:00',
    venue: 'University Sports Ground',
    summary:
      'Track and field finals, inter-department relays and the closing trophy ceremony on the main ground.',
    description:
      'The annual meet closes the sporting calendar with a full day of track and field events. Departments field teams for relays and the tug-of-war, while individual finals run alongside on the second track. Spectator seating opens at 06:30 and the trophy ceremony starts at 17:00.',
    organizer: 'Department of Physical Education',
    capacity: 1200,
    seatsLeft: 486,
    highlights: [
      'Inter-department relay finals',
      'Field events running all day on the outer track',
      'Closing trophy ceremony at 17:00'
    ],
    tags: ['Athletics', 'Track', 'Team']
  }),
  Object.freeze({
    id: 'robotics-ai-expo-2027',
    title: 'Robotics & AI Expo',
    category: 'technical',
    date: '2027-03-21',
    startTime: '10:00',
    endTime: '17:00',
    venue: 'Engineering Atrium',
    summary:
      'A curated expo of student robotics builds and applied machine-learning projects with live demonstrations.',
    description:
      'The expo is a quieter, demo-first companion to Tech Fest. Twenty-four selected projects are exhibited in the atrium, each with a scheduled live demonstration. Faculty reviewers walk the floor in the morning and students vote for the people\'s choice award until 16:00.',
    organizer: 'Robotics and Automation Club',
    capacity: 500,
    seatsLeft: 203,
    highlights: [
      'Twenty-four curated project exhibits',
      'Scheduled live demonstrations every half hour',
      'People\'s choice award voted by attendees'
    ],
    tags: ['Robotics', 'Machine learning', 'Expo']
  }),
  Object.freeze({
    id: 'open-mic-poetry-2027',
    title: 'Open Mic & Poetry Night',
    category: 'cultural',
    date: '2027-04-03',
    startTime: '18:00',
    endTime: '21:00',
    venue: 'Student Lounge, Block B',
    summary:
      'An informal evening of spoken word, acoustic sets and open-stage sign-ups in the student lounge.',
    description:
      'A low-key, high-energy evening hosted by the literary society. The first hour is curated performances; the rest of the night is an open stage with sign-ups taken at the door. Acoustic instruments are welcome and a keyboard is set up on stage.',
    organizer: 'Literary Society',
    capacity: 150,
    seatsLeft: 74,
    highlights: [
      'Curated spoken-word set in the first hour',
      'Open-stage sign-ups available on the night',
      'Keyboard and acoustic amplification provided'
    ],
    tags: ['Spoken word', 'Acoustic', 'Open stage']
  })
]);

/**
 * Returns a shallow copy of every event so callers can never mutate the dataset.
 * @returns {Readonly<object>[]}
 */
function getAllEvents() {
  return [...EVENTS];
}

/**
 * Looks up a single event by its slug identifier.
 * @param {string} id
 * @returns {Readonly<object>|undefined}
 */
function getEventById(id) {
  return EVENTS.find((event) => event.id === id);
}

/**
 * Resolves a category slug (case-insensitive) against the catalogue.
 * @param {string} slug
 * @returns {string|null} The canonical slug, or null when unknown.
 */
function resolveCategorySlug(slug) {
  if (typeof slug !== 'string') return null;
  const normalised = slug.trim().toLowerCase();
  const match = CATEGORIES.find((category) => category.slug === normalised);
  return match ? match.slug : null;
}

/**
 * Lists events, soonest first, optionally filtered by category slug.
 * @param {{category?: string}} [options]
 * @returns {Readonly<object>[]}
 */
function listEvents(options = {}) {
  const { category } = options;
  const events = category
    ? EVENTS.filter((event) => event.category === category)
    : [...EVENTS];

  return events.sort((a, b) => (a.date + a.startTime).localeCompare(b.date + b.startTime));
}

module.exports = {
  CATEGORIES,
  EVENTS,
  getAllEvents,
  getEventById,
  listEvents,
  resolveCategorySlug
};
