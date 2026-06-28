-- boxtty event hooks
-- Copy to ~/.config/boxtty/hooks.lua and boxtty runs it on each event, with the
-- event in the environment. The `boxtty` table drives the running app over the
-- control socket (same API as `boxtty run`/the CLI).
--
-- Env vars set per event:
--   BOXTTY_EVENT        e.g. "message_received"
--   BOXTTY_THREAD_ID    numeric thread id (use with boxtty.archive/star/... )
--   BOXTTY_FROM         sender display name
--   BOXTTY_FROM_EMAIL   sender email
--   BOXTTY_SUBJECT      subject line
--   BOXTTY_ACCOUNT      the receiving account's email

local event   = os.getenv("BOXTTY_EVENT")
local id      = tonumber(os.getenv("BOXTTY_THREAD_ID") or "")
local from    = os.getenv("BOXTTY_FROM") or ""
local subject = os.getenv("BOXTTY_SUBJECT") or ""

if event == "message_received" and id then
  -- auto-archive CI noise
  if from:find("GitHub") and subject:lower():find("run failed") == nil then
    boxtty.archive(id)
  end

  -- star anything from your boss
  if from:find("Jane Doe") then
    boxtty.star(id)
  end

  -- desktop ping for a VIP
  if from:find("billing@stripe.com") then
    boxtty.notify("💸 Stripe: " .. subject)
  end
end
