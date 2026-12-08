set windows-shell := ["cmd", "/c"]

default:
    @just --list

fmt:
    stylua .

fmt-check:
    stylua --check .

lint:
    selene src tests

portability:
    lune run tests/checks/portability.luau

check: fmt-check lint portability

unit:
    lune run tests/unit

oracle-fetch *args:
    lune run tests/oracle/main.luau fetch {{args}}

oracle-build *args:
    lune run tests/oracle/main.luau build {{args}}

oracle *args:
    lune run tests/conformance/main.luau oracle {{args}}

conformance *args:
    lune run tests/conformance/main.luau conformance {{args}}

conformance-o2 *args:
    lune run tests/conformance/main.luau o2 {{args}}

test: check unit conformance

setup:
    lune setup

run:
    lune run src/init.luau

watch:
    bacon
