local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local GetTime = GetTime

-- Carries work orders between players' addons with addon messages (WorkOrdersProtocol.lua):
-- broadcast on the realm's hidden work orders channel and in the guild, whispered between two
-- players. Every poster sends a small digest of its posts (their revision and count) now and
-- then and as they change; whoever sees a revision it does not have whispers the poster for the
-- posts, and the poster whispers them back. A poster whose digests stop is offline (Board).
-- Offers for work orders and their answers are whispered between the two players. Messages go out
-- one at a time from a queue, waiting whenever the game throttles them.
local Comms = {}
ns.Comms = Comms

local Protocol = ns.Protocol
local RESULT = Enum.SendAddonMessageResult

-- The hidden channel's name. It is joined this long (seconds) after login, so the game's own
-- channels take the first numbers, and gets this long to answer.
local CHANNEL_NAME = "JukahamaWorkOrders"
local JOIN_DELAY = 10
-- Seconds between digests; after a change to the player's posts, before its digest (so a burst
-- of changes sends one).
local DIGEST_SECONDS = 300
local CHANGE_DELAY = 3
-- Seconds between two messages sent, and the wait after the game throttled one.
local SEND_INTERVAL = 0.5
local THROTTLE_WAIT = 2
-- The most messages waiting to go out.
local MAX_QUEUE = 120
-- Seconds before asking a poster for its posts again, and before answering one player's query or
-- hello again; the longest wait before answering a hello (spread, so a hello is not answered by
-- everyone at once).
local ASK_COOLDOWN = 30
local ANSWER_COOLDOWN = 20
local HELLO_REPLY_MAX_DELAY = 8
-- Seconds between two refreshes the player asks for (answers to a hello are held back for
-- ANSWER_COOLDOWN anyway, so sooner would bring nothing).
local REFRESH_SECONDS = 30
Comms.REFRESH_SECONDS = REFRESH_SECONDS
-- How long the transport check waits for its own messages to come back.
local SELF_TEST_SECONDS = 5

local SendPosts
-- The send queue: parallel lists of texts, chat types and targets, from first to last.
local queueTexts, queueTypes, queueTargets = {}, {}, {}
local queueFirst, queueLast = 1, 0
local sendTicker
local resumeAt = 0
local isEnabled = false
-- Player -> when their last query, and their last hello, was answered.
local queryAnsweredAt, helloAnsweredAt = {}, {}
-- Reused for splitting each message received.
local fields = {}
-- While the transport check runs: the chat types its own messages came back on.
local selfTest
-- When the player last asked for a refresh.
local refreshedAt = -math.huge

-- The module's settings.
local function GetSettings()
  return ns.module.db
end

-- Returns the hidden channel's number, or nil while it is not joined.
local function GetChannelNumber()
  local number = GetChannelName(CHANNEL_NAME)
  return type(number) == "number" and number > 0 and number or nil
end

-- Sends the first message waiting; stops the ticker once none waits.
local function SendNext()
  if queueFirst > queueLast then
    sendTicker:Cancel()
    sendTicker = nil
    queueFirst, queueLast = 1, 0
    return
  end
  if GetTime() < resumeAt then
    return
  end
  local text, chatType, target = queueTexts[queueFirst], queueTypes[queueFirst],
    queueTargets[queueFirst]
  local result
  if chatType == "CHANNEL" then
    target = GetChannelNumber()
  end
  if chatType ~= "CHANNEL" or target then
    result = C_ChatInfo.SendAddonMessage(Protocol.PREFIX, text, chatType, target)
  end
  if result == RESULT.AddonMessageThrottle or result == RESULT.ChannelThrottle then
    -- Kept first in line, sent again once the game lets more through.
    resumeAt = GetTime() + THROTTLE_WAIT
    return
  end
  queueTexts[queueFirst], queueTypes[queueFirst], queueTargets[queueFirst] = nil, nil, nil
  queueFirst = queueFirst + 1
  if result == RESULT.TargetOffline then
    ns.Board:Forget(target)
  elseif result ~= RESULT.Success then
    Jukahama:Debug(("Work Orders: a %s message was not sent (result %s)"):format(chatType,
      tostring(result)))
  end
end

-- Queues a message (chatType "CHANNEL" for the hidden channel, "GUILD", or "WHISPER" to target).
local function Send(text, chatType, target)
  if queueLast - queueFirst + 1 >= MAX_QUEUE then
    Jukahama:Debug("Work Orders: too many messages waiting; one was dropped")
    return
  end
  queueLast = queueLast + 1
  queueTexts[queueLast], queueTypes[queueLast], queueTargets[queueLast] = text, chatType, target
  if not sendTicker then
    sendTicker = C_Timer.NewTicker(SEND_INTERVAL, SendNext)
  end
end

-- True when count more messages fit in the queue.
local function HasRoom(count)
  return queueLast - queueFirst + 1 + count <= MAX_QUEUE
end

-- Sends a message to everyone the settings share with: the hidden channel and the guild.
local function Broadcast(text)
  local settings = GetSettings()
  if settings.shareOnRealm and GetChannelNumber() then
    Send(text, "CHANNEL")
  end
  if settings.shareInGuild and IsInGuild() then
    Send(text, "GUILD")
  end
end

-- Returns the message for one of the player's posts: a service with the recipes they know of its
-- profession, once its window has been opened.
local function GetPostText(record, post)
  local known = post.kind == Protocol.SERVICE and record.known and record.known[post.profession]
  if known then
    local rows = ns.RECIPES[post.profession] or {}
    return Protocol.Post(record.revision, post, #rows, Protocol.EncodeKnown(rows, known))
  end
  return Protocol.Post(record.revision, post)
end

-- Returns a profession's rows in the recipe data, for reading the recipes a service carries.
local function GetRecipeRows(profession)
  return ns.RECIPES[profession] or {}
end

-- Sends all of the player's posts and their end, by whisper to target or to everyone (chatType
-- nil); all of them or, when the queue has no room for all, none (a part would be dropped).
function SendPosts(chatType, target)
  local record = ns.GetOwnRecord()
  local sends = chatType and 1 or 2
  if not HasRoom((#record.posts + 1) * sends) then
    Jukahama:Debug("Work Orders: too many messages waiting; posts not sent")
    return
  end
  for _, post in ipairs(record.posts) do
    local text = GetPostText(record, post)
    if chatType then
      Send(text, chatType, target)
    else
      Broadcast(text)
    end
  end
  local text = Protocol.End(record.revision, #record.posts)
  if chatType then
    Send(text, chatType, target)
  else
    Broadcast(text)
  end
end

-- Returns the digest of the player's posts.
local function GetDigest()
  local record = ns.GetOwnRecord()
  return Protocol.Digest(record.revision, #record.posts)
end

-- Sends the digest to everyone.
local function BroadcastDigest()
  Broadcast(GetDigest())
end

-- Whispers the player's posts to someone who asked, at most once per ANSWER_COOLDOWN.
local function SendPostsTo(target)
  local now = GetTime()
  if now - (queryAnsweredAt[target] or -math.huge) < ANSWER_COOLDOWN then
    return
  end
  queryAnsweredAt[target] = now
  SendPosts("WHISPER", target)
end

-- Whispers the digest to someone who said hello, after a short random wait.
local function AnswerHello(target)
  local now = GetTime()
  if now - (helloAnsweredAt[target] or -math.huge) < ANSWER_COOLDOWN
      or #ns.GetOwnRecord().posts == 0 then
    return
  end
  helloAnsweredAt[target] = now
  C_Timer.After(math.random() * HELLO_REPLY_MAX_DELAY, function()
    Send(GetDigest(), "WHISPER", target)
  end)
end

-- The forms the player's own name takes in senders, made the first time a message comes. A
-- WoW Forever name has two words ("Juka Hama"), which the game reports as a name and a realm
-- ("Juka-Hama"); a sender may come as either, or as the first word alone.
local ownNames

-- True when a sender is the player.
local function IsPlayer(sender)
  if not ownNames then
    local key = ns.GetPlayerKey()
    ownNames = { [key] = true, [key:gsub("%-", " ")] = true, [key:match("^[^%-]+")] = true }
  end
  return ownNames[sender] == true
end

-- Takes an offer, or an answer to one, from a player.
local function HandleDeal(kind, sender, id, fee)
  if kind == Protocol.OFFER then
    ns.Board:AddOffer(sender, id, fee)
  else
    ns.Board:AnswerSentOffer(sender, id, fee, kind == Protocol.ACCEPT and "accepted" or "declined")
  end
end

-- Whispers an offer or answer; one to the player themselves (offering on their own work order
-- while testing, /juka orders self) is taken here, as the game does not echo whispers to oneself.
local function SendDeal(kind, id, fee, target)
  if IsPlayer(target) then
    HandleDeal(kind, target, id, fee)
  else
    Send(Protocol.Deal(kind, id, fee), "WHISPER", target)
  end
end

-- Reads a message from another player's addon. Anything not as it must be is dropped.
local function OnAddonMessage(_, _, prefix, text, chatType, sender)
  if prefix ~= Protocol.PREFIX or issecretvalue(text) or issecretvalue(sender) then
    return
  end
  -- Senders are kept as the game reports them: that is the name a whisper reaches.
  if IsPlayer(sender) then
    if selfTest then
      selfTest[chatType] = true
    end
    return
  end
  if selfTest and not selfTest.firstSender then
    selfTest.firstSender = sender
  end
  if C_FriendList.IsIgnored(sender) then
    return
  end
  local kind = Protocol.Split(text, fields)
  if kind == Protocol.DIGEST then
    local revision, count = Protocol.Number(fields, 3), Protocol.Number(fields, 4)
    if revision and count and ns.Board:NoteDigest(sender, revision, count, ASK_COOLDOWN) then
      Send(Protocol.Query(revision), "WHISPER", sender)
    end
  elseif kind == Protocol.HELLO then
    if chatType ~= "WHISPER" then
      AnswerHello(sender)
    end
  elseif kind == Protocol.POST then
    local revision = Protocol.Number(fields, 3)
    local post = revision and Protocol.ReadPost(fields, ns.PROFESSIONS, ns.IsRecipe, GetRecipeRows)
    if post then
      ns.Board:AddPendingPost(sender, revision, post)
    end
  elseif kind == Protocol.END then
    local revision, count = Protocol.Number(fields, 3), Protocol.Number(fields, 4)
    if revision and count then
      ns.Board:FinishPosts(sender, revision, count)
    end
  elseif chatType ~= "WHISPER" then
    -- Queries, offers and answers are between two players only.
    return
  elseif kind == Protocol.QUERY then
    SendPostsTo(sender)
  elseif kind == Protocol.OFFER or kind == Protocol.ACCEPT or kind == Protocol.DECLINE then
    local id, fee = Protocol.ReadDeal(fields)
    if id then
      HandleDeal(kind, sender, id, fee)
    end
  end
end

-- Hides the game's notices about the hidden channel (joined, left) from the chat windows.
local function FilterChannelNotice(_, _, _, _, _, _, _, _, _, _, channelBaseName)
  return type(channelBaseName) == "string" and not issecretvalue(channelBaseName)
    and channelBaseName:lower() == CHANNEL_NAME:lower()
end

-- Says hello and sends the digest, so others show the player's posts and answer with theirs.
local function Announce()
  Broadcast(Protocol.Hello())
  BroadcastDigest()
end

-- Joins the hidden channel when the settings share on the realm, then announces.
local function JoinChannel()
  if GetSettings().shareOnRealm and not GetChannelNumber() then
    -- UNVERIFIED: JoinTemporaryChannel's arguments (Blizzard documents none; the channel's name
    -- first, as other addons on Forever call it).
    JoinTemporaryChannel(CHANNEL_NAME)
    -- The join's answer comes as a channel notice; give it a moment.
    C_Timer.After(JOIN_DELAY, Announce)
  else
    Announce()
  end
end

-- Starts once the world has loaded: the channel, the digests, and pruning posters gone quiet.
local function OnEnteringWorld(owner, _, isLogin, isReload)
  Jukahama.Events:Unregister(owner, "PLAYER_ENTERING_WORLD")
  C_Timer.After((isLogin or isReload) and JOIN_DELAY or 0, JoinChannel)
  C_Timer.NewTicker(DIGEST_SECONDS, function()
    -- A player with no posts has nothing to keep alive.
    if #ns.GetOwnRecord().posts > 0 then
      BroadcastDigest()
    end
    ns.Board:Prune()
  end)
end

-- Registers the module's addon messages and starts listening.
function Comms:Enable()
  local result = C_ChatInfo.RegisterAddonMessagePrefix(Protocol.PREFIX)
  if result ~= Enum.RegisterAddonMessagePrefixResult.Success then
    Jukahama:Debug(("Work Orders: the message prefix was not registered (result %s)")
      :format(tostring(result)))
  end
  ChatFrameUtil.AddMessageEventFilter("CHAT_MSG_CHANNEL_NOTICE", FilterChannelNotice)
  Jukahama.Events:Register(Comms, "CHAT_MSG_ADDON", OnAddonMessage)
  Jukahama.Events:Register(Comms, "PLAYER_ENTERING_WORLD", OnEnteringWorld)
  isEnabled = true
end

-- Applies where posts are shared after a change: joins the hidden channel, or leaves it.
function Comms:ApplySettings()
  if not isEnabled then
    return
  end
  if GetSettings().shareOnRealm then
    JoinChannel()
  elseif GetChannelNumber() then
    LeaveChannelByName(CHANNEL_NAME)
  end
end

-- The player's posts changed: sends the new digest shortly (one for a burst of changes).
local isDigestQueued = false
function Comms:OwnPostsChanged()
  if isDigestQueued then
    return
  end
  isDigestQueued = true
  C_Timer.After(CHANGE_DELAY, function()
    isDigestQueued = false
    -- Everyone gets the posts at once, so no one needs to ask; the digest after them matches.
    SendPosts(nil)
    BroadcastDigest()
  end)
end

-- Returns the seconds left before the player may refresh again (0 when they may now).
function Comms:GetRefreshWait()
  return math.max(0, refreshedAt + REFRESH_SECONDS - GetTime())
end

-- The player asked for a refresh: says hello again, so everyone online answers with their
-- digest (and is asked for posts that changed), and drops the posters gone quiet. Does nothing
-- while the last refresh is still too recent.
function Comms:Refresh()
  if not isEnabled or self:GetRefreshWait() > 0 then
    return
  end
  refreshedAt = GetTime()
  Broadcast(Protocol.Hello())
  ns.Board:Prune()
end

-- True when a sender (as the game reports one) is the player.
function Comms:IsPlayer(sender)
  return IsPlayer(sender)
end

-- Offers to craft a poster's work order (its ID) for a fee.
function Comms:SendOffer(poster, id, fee)
  ns.Board:NoteSentOffer(poster, id, fee)
  SendDeal(Protocol.OFFER, id, fee, poster)
end

-- Accepts a crafter's offer for one of the player's work orders, and declines the others.
function Comms:AcceptOffer(id, sender)
  local fee, others = ns.Board:AcceptOffer(id, sender)
  if not fee then
    return
  end
  SendDeal(Protocol.ACCEPT, id, fee, sender)
  for _, other in ipairs(others) do
    SendDeal(Protocol.DECLINE, id, other.fee, other.sender)
  end
end

-- Declines a crafter's offer for one of the player's work orders.
function Comms:DeclineOffer(id, sender)
  local fee = ns.Board:DeclineOffer(id, sender)
  if fee then
    SendDeal(Protocol.DECLINE, id, fee, sender)
  end
end

-- Ends the agreement on one of the player's work orders: its crafter hears their offer is
-- declined, and the work order takes offers again.
function Comms:ReleaseOrder(id)
  local taker, fee = ns.Board:ReleaseOwnPost(id)
  if taker and fee then
    SendDeal(Protocol.DECLINE, id, fee, taker)
  end
end

-- True while the hidden channel is joined.
function Comms:IsOnRealm()
  return GetChannelNumber() ~= nil
end

-- Checks the transport on this client alone: sends the digest on each way it shares and
-- reports which came back (the game echoes a player's own channel and guild messages).
function Comms:RunSelfTest()
  selfTest = {}
  local number = GetChannelNumber()
  Jukahama:Print(number and L["Work orders channel: joined (number %d)."]:format(number)
    or L["Work orders channel: not joined."])
  Jukahama:Print(IsInGuild() and L["Guild: yes."] or L["Guild: no."])
  BroadcastDigest()
  C_Timer.After(SELF_TEST_SECONDS, function()
    Jukahama:Print(L["Came back on the channel: %s; in the guild: %s."]:format(
      selfTest.CHANNEL and L["yes"] or L["no"], selfTest.GUILD and L["yes"] or L["no"]))
    Jukahama:Print(L["You are known as %s; another player heard: %s."]:format(
      ns.GetPlayerKey(), selfTest.firstSender or L["no one"]))
    selfTest = nil
  end)
end
