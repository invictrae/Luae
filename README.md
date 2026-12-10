# Luae

A Luau 0.749 implementation written in Luau.

## CLI

The CLI runs on the Lune host:

```sh
lune run src/cli.luau <command> [options] [file] [args...]
```

### run

```sh
lune run src/cli.luau run [-O<n>] [-g<n>] <file> [args...]
```

Compiles and runs `file` with `@<file>` as the chunk name. Trailing tokens become
the chunk's varargs; no `arg` table is created.

### compile

```sh
lune run src/cli.luau compile [-O<n>] [-g<n>] <file> [-o <out>]
```

Writes a v14 module chunk to `<file>.luac`, or to `out`. Binary data never goes
to stdout.

### repl

```sh
lune run src/cli.luau repl [-O<n>] [-g<n>]
```

Reads lines from stdin under the chunk name `=stdin`. Each line is tried first as
`return <line>`, then as statements. Non-empty results echo through the
environment's `print`, and every line shares one environment.

### Options and exit codes

- `-O<n>`: optimization level 0-2 (default 1).
- `-g<n>`: debug level 0-2 (default 1).
- `-h`, `--help`: print usage.

Exit codes: `0` success, `1` compile or runtime error (including an unreadable
input path), `2` usage error (bad flag, missing file argument, unknown command).
Usage text for an error goes to stderr.
