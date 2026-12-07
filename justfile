set windows-shell := ["cmd", "/c"]

default:
    @just --list

fmt:
    stylua .

fmt-check:
    stylua --check .

lint:
    selene .

portability:
    lune run tests/checks/portability.luau

check: fmt-check lint portability

unit:
    lune run tests/unit

setup:
    lune setup

run:
    lune run src/init.luau

watch:
    bacon
