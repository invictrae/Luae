set windows-shell := ["powershell.exe", "-NoLogo", "-Command"]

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
    lune run src/main.luau

watch:
    bacon
