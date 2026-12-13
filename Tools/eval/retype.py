"""同一セッションで技術文書を二度入力し、選び直しによる変化を測る。"""
import json

from longform import describe, load, replay, summarize


def main():
    rows = json.loads(load("mdn"))
    attempts = replay(json.dumps(rows * 2).encode())
    describe("初回", summarize(rows, attempts[:len(rows)]))
    describe("再入力", summarize(rows, attempts[len(rows):]))


if __name__ == "__main__":
    main()
