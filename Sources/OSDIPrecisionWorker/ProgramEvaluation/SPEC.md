# Phi validation and transfer

Retain arbitrary edge order, same-block destination ownership and per-block
uniqueness of each (destination, predecessor) pair. Validate duplicates before
moving to another block. The witness for a selected predecessor must include
exactly one edge for every destination. Stage all selected sources in wire
order before testing coverage and before any write. Preserve missing-edge,
invalid-source and work failure precedence, observer order, poison handling,
range identity, simultaneous transfers and the public program format.

For k edges in an admissible block, use bounded linear work in preparation
and on each visit. Use no new persistent bytes or request allocations.
A temporary key sort must fit within the later staging capacity and restore
the arena on either outcome. Preserve the original exact check when even
temporary space cannot fit and the program cannot reach ready. Never weaken
an invalid program to success because storage is short.

Require equivalent cold and repeated observations, exact work and arena
boundaries, rejection of nonadjacent duplicates, missing inputs and wrong
owners, actual point and range execution, sanitizer coverage and alternating
before/after measurements. Keep published worker identities immutable.
