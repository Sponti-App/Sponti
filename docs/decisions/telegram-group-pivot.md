# Telegram Group Pivot

## Decision

Decided 2026-12-22 (Patrick).

- Public Sponti stops. This repo and its deploy stay as they are, as the
  bootcamp case study (and portfolio piece). There's no further tester round
  and no app stores: Milestones 2 and 3 of the roadmap are dropped.
- The next version is a private tool for one friends group, and it lives in
  Telegram: a bot in the group chat plus a Telegram Mini App (the web app that
  opens inside Telegram). Other groups installing it is a v2 idea at most.
- It's built in a new repo. That repo starts almost empty, and pieces come
  over from this one only when they're needed (brand tokens, icons, date
  formatting, map pins, the flare drawer). It's one Next.js app (Mini App, API
  routes and the bot's webhook) plus MongoDB. There's no `auth-server`:
  identity comes from Telegram's signed login data, checked on the server.
- The UI is German and lowercase. "Flare" becomes **plan**. Joining is
  **bin dabei**, the map is **was ist los?** and the calendar is
  **demnächst**. A plan is still one object, and its timing decides where it
  shows.
- Scope for v1:
  - One group. Plans are visible only to that group.
  - Sharing your location is opt-in, per plan, and ends with the plan.
  - Friends who aren't on Telegram are out of scope.
  - Whether the bot reads every message is still open (below).
- Chat rules: one card per plan, edited in place. The group gets a new
  message only when a plan is new. Everything else (joins, changes,
  reminders) goes to the person in a private chat with the bot.

Prototype: the "Plan-Bot im Telegram-Gruppenchat" canvas
(https://claude.ai/artifact/GUHfG5sgtGy2Nqw8vj3T9F, private until shared). It
has the group chat, the Mini App and all nine bot message states.

## Telegram limits that shape the design

- A bot can't put a permanent button in a group's header. The way in is a
  welcome message from the bot with a link button
  (`t.me/<bot>/<app>?startapp=…`), pinned by the admin. Recent Telegram apps
  show that button right in the pinned bar. In the private chat with the bot
  there is a real menu button next to the text field.
- Buttons that open a Mini App directly only work in private chats. In a
  group, every "öffnen" or "ansehen" is a link button to the Mini App's direct
  link.
- By default a bot in a group only sees commands, @mentions and replies to
  itself. Picking up shared locations or plain chat needs privacy mode off, or
  the bot made a group admin.
- The bot API can't list a group's members. The server checks each user who
  opens the Mini App with `getChatMember` before showing the group's plans.
- A bot can only message someone privately once that person has started a
  chat with it.

## User flows

1. **Setup (admin):** the admin adds the bot. The bot posts one welcome
   message with an "öffnen" button, and the admin pins it.
2. **A plan from the chat (planner):** `/plan pizza bei zola 20 uhr`, and the
   bot posts the plan card. If the time is missing, the bot asks with time
   buttons that only the sender can answer. A shared location gets the reply
   "daraus einen plan machen?" with jetzt / in 1 std / heute abend / nein
   danke, but only if the bot reads all messages.
3. **A plan from the app (planner):** "neuer plan" → what, when, where → the
   bot posts the same card in the group.
4. **Joining (joiner):** "bin dabei" on the card, without opening anything.
   Or "ansehen" opens the app on that plan. The card is edited ("3 dabei:
   anna, max, du").
5. **"What's on?" (wonderer):** the pinned button opens the app: the map and
   "gerade & gleich" under jetzt, and plans by day under demnächst.
6. **Changes and endings:** when the host changes the time, the card is edited
   and the people who joined get a private message. At start time the card
   says "läuft gerade". Afterwards it says "vorbei", its buttons go, and the
   plan moves to the folded "vorbei" list in the app.

## User stories (v1)

- As a group member, I can type `/plan <what> <when>` so the group sees the
  plan without anyone leaving the chat. The bot understands heute, morgen,
  weekdays, "20 uhr", "20:30" and "jetzt", and asks when the time is missing.
- As a group member, I can tap "bin dabei" on a card, and tap again to undo,
  without opening the app.
- As a group member, I can open the app from the pinned message and see this
  group's plans on a map (jetzt) and by day (demnächst), with no sign-up.
- As a group member, I can open one plan from its card and see where, when
  and who's going.
- As a group member, I can start a plan from the app, and it appears in the
  chat as a card.
- As someone joining, I can choose to share my location for one plan, so the
  host sees how far away I am. It stops when the plan ends.
- As a host, I get a private message when someone joins, and the people who
  joined get one when I change the time.
- As someone outside the group, I see nothing, even with the app's link.

## Open questions

- Does the bot read every message? That decides whether shared locations and
  plain chat can turn into plans.
- Reusing code: this repo is a team project in the `Sponti-App` organization,
  so check with the other three before copying code into a personal repo.
- Hosting: Vercel plus a hosted MongoDB, or the team's netcup VPS.
- Map tiles: Google Maps (needs an API key, as Sponti does now) or an
  OpenStreetMap-based map (no key).
- A plan typed in chat without a place has no pin. It shows in the lists
  only.
- The app's name. "Sponti" is fine for a private tool, and the plan is to
  keep it unless that changes.

## Reason

- The tester round fizzled, there's no wish to be in the app stores, and other
  apps with similar names exist, one of which (Sponties) has threatened legal
  action over the name. Sponti was always meant as a tool for one circle of
  friends.
- Testers didn't understand what Sponti is or how to use it (#370). In the
  group chat there's nothing to explain: plans are already made there, and
  the app opens from them.
- Telegram brings identity (no sign-up), notifications (bot messages instead
  of device push) and distribution (no install). That removes most of
  Milestones 2 and 3 and the email-and-password onboarding.
- The group is mostly German, and the "flare" metaphor doesn't land with
  them. "Plan" needs no explaining.

## Consequence

- The roadmap in `CLAUDE.md` (the tester build, #274, #370 and the milestones
  after it) no longer drives work in this repo. It's kept as a case study,
  and its roadmap section should point here.
- Most of this repo's machinery has no counterpart in the new app: the auth
  server, Capacitor and store prep, profile privacy for strangers, invite
  links for people not on Sponti, QR connect, the intro slides and the
  feature-flag profiles.
- Building order in the new repo: a spike first (bot, Mini App, Telegram
  sign-in and the map, tested in a private test group on two phones), then
  the plan model and API, map and pins, bot cards with "bin dabei", the
  composer, the plan drawer with location sharing, and the calendar.
