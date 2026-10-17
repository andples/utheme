# utheme: handoff

- The plan is in DESIGN.md. Follow its milestones (M0 first: engine + CLI).
- Swift Package, macOS 14+, developed on the Mac. The Omarchy box only has the
  reference implementation (`/usr/share/omarchy/bin/omarchy-theme-set*`,
  `/usr/share/omarchy/default/themed/*.tpl`). Use it to generate parity fixtures.
- Never rewrite a user's config file. Only add marker-wrapped include lines,
  with consent (DESIGN.md §4.2).
- Repo is private. Going public or releasing needs explicit approval.
- Commit after each working step.
