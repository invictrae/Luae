set windows-shell := ["cmd", "/c"]

default:
    @just --list

fmt:
    stylua .

fmt-check:
    stylua --check .

lint:
    selene .

check: fmt-check lint

setup:
    lune setup

run:
    lune run src/init.luau

watch:
    bacon
