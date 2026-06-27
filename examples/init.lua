-- ~/.config/boxtty/init.lua — run with `boxtty run`
-- The boxtty.* table drives the running app over the control socket.

-- Triage: archive CI noise, keep family starred, surface the count.
for _, t in ipairs(boxtty.list().threads) do
  if t.from == "GitHub" or t.subject:find("CI passed") then
    boxtty.archive(t.id)
  end
end

print("inbox unread: " .. boxtty.unread())

-- Other verbs:
--   boxtty.select("starred"); boxtty.open(id); boxtty.trash(id)
--   boxtty.read(id); boxtty.snooze(id); boxtty.reload()
--   boxtty.send{ to = "a@b.com", subject = "hi", body = "sent from lua" }
