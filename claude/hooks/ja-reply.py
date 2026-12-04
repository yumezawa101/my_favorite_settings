#!/usr/bin/env python3
"""返答を日本語にするための hook。

  ja-reply.py remind : UserPromptSubmit 用。毎回「日本語で返す」を文脈に足す。
  ja-reply.py check  : Stop 用。最後の返答が英語中心なら止めて、日本語で書き直させる。
"""
import json
import re
import sys

REMIND = (
    "【返答の言語】ユーザーへの返答は、途中の一言も最終報告もすべて日本語で書く。"
    "英語のツール結果やログを読んだ直後でも英語に引きずられない。"
    "コマンド名・ファイル名・エラーメッセージ・固有名詞は原文のままでよい。"
)

JP = re.compile(r"[぀-ヿ㐀-鿿ｦ-ﾟ]")
EN = re.compile(r"[A-Za-z]")


def strip_noise(text):
    text = re.sub(r"```.*?```", " ", text, flags=re.S)  # コードブロック
    text = re.sub(r"`[^`\n]*`", " ", text)  # インラインコード
    text = re.sub(r"https?://\S+", " ", text)  # URL
    text = re.sub(r"\S+[/\\]\S+", " ", text)  # パス
    return text


def last_reply(data):
    msg = data.get("last_assistant_message")
    if isinstance(msg, str) and msg.strip():
        return msg
    path = data.get("transcript_path")
    if not path:
        return ""
    last = ""
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                try:
                    e = json.loads(line)
                except ValueError:
                    continue
                if e.get("type") != "assistant":
                    continue
                content = (e.get("message") or {}).get("content") or []
                if isinstance(content, str):
                    texts = [content]
                else:
                    texts = [c.get("text", "") for c in content
                             if isinstance(c, dict) and c.get("type") == "text"]
                t = "\n".join(x for x in texts if x.strip())
                if t.strip():
                    last = t
    except OSError:
        return ""
    return last


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    try:
        data = json.load(sys.stdin)
    except ValueError:
        data = {}

    if mode == "remind":
        print(json.dumps({"hookSpecificOutput": {
            "hookEventName": "UserPromptSubmit",
            "additionalContext": REMIND}}, ensure_ascii=False))
        return

    if mode == "check":
        if data.get("stop_hook_active"):
            return  # 書き直しのあとは二度止めない
        text = strip_noise(last_reply(data))
        jp = len(JP.findall(text))
        en = len(EN.findall(text))
        # 英字が80字を超え、かつ日本語の文字の3倍を超えたら英語中心とみなす
        if en > 80 and en > jp * 3:
            print(json.dumps({
                "decision": "block",
                "reason": ("直前の返答が英語中心でした（英字 %d・日本語 %d 字）。"
                           "同じ内容を日本語で書き直して、もう一度返答してください。"
                           "コマンド名・ファイル名・固有名詞は原文のままでよい。") % (en, jp),
            }, ensure_ascii=False))


if __name__ == "__main__":
    main()
