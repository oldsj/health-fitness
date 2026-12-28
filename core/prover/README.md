# The prover

This folder is a copy of the one in the owner's app template (`oldsj/template-app`, `template/.template/prover`), which
the rules of this app don't get by themselves, because they aren't a Rust Worker. Only this page and a few names of
folders differ. What is proved here is in [architecture.md](../../docs/architecture.md#what-is-proved).

`make prove` has [Verus](https://github.com/verus-lang/verus) check that every crate using `vstd` keeps the promises
it makes, for every input. The first run installs it (150 MB, and 600 MB for its Rust, which `core/` uses too); after
that it takes a few seconds. It needs rustup, curl and unzip, and on Linux Ubuntu 24.04, Debian 13 or newer.

It checks three things: that false claims are still refused (`refused/`), that a crate trusts nothing new, and that the
crate is proved. To start another proved crate, copy the first one; `prove` finds it by itself.

## What a proof says

The code does what its `ensures` lines say, for every input. It doesn't say that the promise is the one we meant, that
callers pass the right thing, that lists fit in memory, or that the tools themselves are right. So add a few property
tests on the compiled code, and worked examples where the meaning isn't obvious.

## Changing a proved function

- Change the code and its `ensures` together, then run `prove`. A failure names the line. An `assert` just before it
  finds the step the prover misses.
- Never weaken a promise, or mark anything trusted, to get a proof through. Take the function out of the crate and say so.
- A second agent, one that didn't write them, reads every changed `ensures` line and the `spec fn`s it uses.
- Functions that others can call ask nothing of them (`requires`). Nobody checks callers, so answer `None` instead.
- Multiplying two unknowns goes one small step at a time, `by (nonlinear_arith)`.
- Loops are `for i in 0..n`, with no `&mut` parameters.
- A new prover release: change all of `pins`, the `vstd` versions and `core/rust-toolchain.toml` together, a few times a year.

`prove` calls `verus` itself, not `cargo verus`, which takes one to two minutes. That works while a proved crate depends
only on `vstd`.
