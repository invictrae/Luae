set windows-shell := ["cmd", "/c"]

default:
    @just --list

fmt:
    stylua .

fmt-check:
    stylua --check .

lint:
    selene src tests bench

portability:
    lune run tests/checks/portability.luau

private-references:
    lune run tests/checks/private-references.luau

check: fmt-check lint portability private-references

unit:
    lune run tests/unit

# build this after running `just oracle-build`
probe-build:
    c++ -O2 -std=c++17 -I build/upstream-0.749/VM/include -I build/upstream-0.749/Compiler/include -I build/upstream-0.749/Common/include -I build/upstream-0.749/Ast/include -I build/upstream-0.749/Bytecode/include tests/probe/main.cpp build/upstream-0.749/build-oracle/libLuau.Compiler.a build/upstream-0.749/build-oracle/libLuau.VM.a build/upstream-0.749/build-oracle/libLuau.Ast.a build/upstream-0.749/build-oracle/libLuau.Bytecode.a build/upstream-0.749/build-oracle/libLuau.Common.a -o build/probe.exe

probe file *args:
    .\build\probe.exe {{file}} {{args}}

oracle-fetch *args:
    lune run tests/oracle/main.luau fetch {{args}}

oracle-build *args:
    lune run tests/oracle/main.luau build {{args}}

oracle *args:
    lune run tests/conformance/main.luau oracle {{args}}

conformance *args:
    lune run tests/conformance/main.luau conformance {{args}}

conformance-case file *args:
    lune run tests/conformance/main.luau conformance --case {{file}} {{args}}

conformance-o2 *args:
    lune run tests/conformance/main.luau o2 {{args}}

bench *args:
    lune run bench/runner.luau {{args}}

bench-quick:
    lune run bench/runner.luau --quick

bench-upstream:
    lune run bench/runner.luau --upstream

bench-bless *args:
    lune run bench/runner.luau --bless {{args}}

release-gate command *args:
    lune run tests/release/main.luau {{command}} {{args}}

test: check unit conformance

setup:
    lune setup

cli *args:
    lune run src/cli.luau {{args}}

run:
    lune run src/init.luau
