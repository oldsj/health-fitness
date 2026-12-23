# Vectors

Invented cases, as JSON, that the Swift and TypeScript tests both read. This is the only folder that may hold a `.csv`, a route or another export, and those are invented too.

Never make a case from someone's real training, injury or goal, even with the numbers changed.

`store/` has a pair for each version of the phone's database: the database as SQL, and the export the app must read from it. Never change a pair whose version has shipped. `NEW_FIXTURES=1 make store` adds the pair for a new version.
