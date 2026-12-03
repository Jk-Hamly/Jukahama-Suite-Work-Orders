local addonName, ns = ...

local GetTime = GetTime

-- What the board knows: the posts of the players heard from (held while their digests keep
-- coming, so a poster who logs off drops out), the playing character's own posts (saved), and
-- the recipes they know; and the deals on work orders: the offers crafters made for the player's
-- orders and the offers the player made for others' (both this session only), and the crafter
-- each of the player's orders was agreed with (its taker and agreed fee, saved on the post).
local Board = {}
ns.Board = Board

-- A poster whose digest has not come for this long (seconds) is taken to be offline; digests
-- come every DIGEST_SECONDS (WorkOrdersComms.lua). The most posters held.
Board.OFFLINE_SECONDS = 720
local MAX_POSTERS = 500
-- The most offers one of the player's work orders holds.
local MAX_OFFERS = 10

-- Sender "Name-Realm" -> { revision, seenAt, posts, pending (posts being received),
-- pendingRevision, askedAt }.
local posters = {}
local posterCount = 0
-- The player's work order ID -> the offers for it ({ sender, fee } each, as they came).
local offers = {}
-- Poster -> their work order ID -> the player's offer for it: { fee, state ("sent", "accepted",
-- "declined") }.
local sentOffers = {}

-- Asks the board's window to show what changed (on the next frame, while it is open).
local function Changed()
  if ns.Window then
    ns.Window:QueueRefresh()
  end
end

-- Returns a sender's record, made when create is set and there is room; nil otherwise.
local function GetPoster(sender, create)
  local poster = posters[sender]
  if not poster and create and posterCount < MAX_POSTERS then
    poster = { revision = -1, seenAt = 0, posts = {}, pending = {}, askedAt = -math.huge }
    posters[sender] = poster
    posterCount = posterCount + 1
  end
  return poster
end

-- Notes a sender's digest (their posts' revision and count). Returns true when their posts
-- changed since last heard and they have not been asked within askCooldown seconds (the caller
-- then asks for them); a sender with no posts needs no asking.
function Board:NoteDigest(sender, revision, count, askCooldown)
  -- A player with no posts takes no room unless already held (their posts just went).
  local poster = GetPoster(sender, count > 0)
  if not poster then
    return false
  end
  local now = GetTime()
  local wasOffline = now - poster.seenAt > self.OFFLINE_SECONDS
  poster.seenAt = now
  if wasOffline and #poster.posts > 0 then
    Changed()
  end
  if count == 0 and poster.revision ~= revision then
    if #poster.posts > 0 then
      Changed()
    end
    poster.posts, poster.revision = {}, revision
  end
  if poster.revision == revision or now - poster.askedAt < askCooldown then
    return false
  end
  poster.askedAt = now
  -- Whatever came of an earlier answer is dropped, so the new one starts clean.
  poster.pending, poster.pendingRevision = {}, nil
  return true
end

-- Takes one of a sender's posts while they are being sent (revision: the posts' revision);
-- the posts replace the sender's old ones once all have come (FinishPosts).
function Board:AddPendingPost(sender, revision, post)
  local poster = GetPoster(sender, true)
  if not poster then
    return
  end
  if poster.pendingRevision ~= revision then
    poster.pending, poster.pendingRevision = {}, revision
  end
  if #poster.pending < ns.Protocol.MAX_POSTS then
    poster.pending[#poster.pending + 1] = post
  end
end

-- Ends a sender's posts: when all count came, they become the sender's posts.
function Board:FinishPosts(sender, revision, count)
  local poster = GetPoster(sender, count > 0)
  if not poster then
    return
  end
  local pending = poster.pendingRevision == revision and poster.pending or {}
  if #pending ~= count then
    -- Some were lost on the way: dropped, so the next sending starts clean.
    poster.pending, poster.pendingRevision = {}, nil
    return
  end
  poster.posts, poster.revision = pending, revision
  poster.pending, poster.pendingRevision = {}, nil
  poster.seenAt = GetTime()
  Changed()
end

-- Drops a sender who is offline (a whisper to them could not be delivered).
function Board:Forget(sender)
  if posters[sender] then
    posters[sender] = nil
    posterCount = posterCount - 1
    Changed()
  end
end

-- Drops the posters not heard from for long, so the board holds only those online.
function Board:Prune()
  local now = GetTime()
  for sender, poster in pairs(posters) do
    if now - poster.seenAt > self.OFFLINE_SECONDS * 2 then
      posters[sender] = nil
      posterCount = posterCount - 1
    end
  end
  Changed()
end

-- Calls fn(sender, post) for every post of a poster online.
function Board:ForEachPost(fn)
  local now = GetTime()
  for sender, poster in pairs(posters) do
    if now - poster.seenAt <= self.OFFLINE_SECONDS then
      for _, post in ipairs(poster.posts) do
        fn(sender, post)
      end
    end
  end
end

-- Returns one of a sender's posts by its ID, or nil.
function Board:GetPost(sender, id)
  local poster = posters[sender]
  for _, post in ipairs(poster and poster.posts or {}) do
    if post.id == id then
      return post
    end
  end
end

-- Returns the playing character's own posts, in order.
function Board:GetOwnPosts()
  return ns.GetOwnRecord().posts
end

-- Returns one of the player's own posts by its ID, or nil.
function Board:GetOwnPost(id)
  for _, post in ipairs(self:GetOwnPosts()) do
    if post.id == id then
      return post
    end
  end
end

-- The player's own posts changed: a new revision, announced to the others.
local function OwnChanged()
  local record = ns.GetOwnRecord()
  record.revision = record.revision + 1
  ns.Comms:OwnPostsChanged()
  -- Trades are watched only while a work order is agreed.
  if ns.Trade then
    ns.Trade:Update()
  end
  Changed()
end

-- Adds a post of the player's ({ kind, profession, recipe, materials, fee, note }). Returns
-- false when they already have the most posts allowed.
function Board:AddOwnPost(post)
  local record = ns.GetOwnRecord()
  if #record.posts >= ns.Protocol.MAX_POSTS then
    return false
  end
  post.id, record.nextID = record.nextID, record.nextID + 1
  post.note = ns.Protocol.CleanNote(post.note)
  record.posts[#record.posts + 1] = post
  OwnChanged()
  return true
end

-- Returns the player's live service for a profession, or nil.
function Board:GetOwnService(profession)
  for _, post in ipairs(self:GetOwnPosts()) do
    if post.kind == ns.Protocol.SERVICE and post.profession == profession then
      return post
    end
  end
end

-- Changes one of the player's posts in place (its materials code, fee and note), sent out again.
function Board:UpdateOwnPost(id, materials, fee, note)
  local post = self:GetOwnPost(id)
  if post and (post.materials ~= materials or post.fee ~= fee or post.note ~= note) then
    post.materials, post.fee, post.note = materials, fee, note
    OwnChanged()
  end
end

-- Removes one of the player's posts (done, or no longer wanted), and the offers for it.
function Board:RemoveOwnPost(id)
  local posts = self:GetOwnPosts()
  for i = #posts, 1, -1 do
    if posts[i].id == id then
      table.remove(posts, i)
    end
  end
  offers[id] = nil
  OwnChanged()
end

-- Returns one of the player's work orders still open to offers (not agreed with a crafter), or
-- nil.
local function GetOpenOrder(id)
  local post = Board:GetOwnPost(id)
  if post and post.kind == ns.Protocol.ORDER and not post.taker then
    return post
  end
end

-- Takes a crafter's offer for one of the player's open work orders; a second from the same
-- crafter replaces their first. Returns true when it was taken.
function Board:AddOffer(sender, id, fee)
  if not GetOpenOrder(id) then
    return false
  end
  local list = offers[id] or {}
  for _, offer in ipairs(list) do
    if offer.sender == sender then
      offer.fee = fee
      Changed()
      return true
    end
  end
  if #list >= MAX_OFFERS then
    return false
  end
  list[#list + 1] = { sender = sender, fee = fee }
  offers[id] = list
  Changed()
  return true
end

-- Returns the offers for one of the player's work orders ({ sender, fee } each; none: empty).
function Board:GetOffers(id)
  return offers[id] or {}
end

-- Returns a crafter's offer for one of the player's work orders and its index, or nil.
local function FindOffer(id, sender)
  for index, offer in ipairs(offers[id] or {}) do
    if offer.sender == sender then
      return offer, index
    end
  end
end

-- Accepts a crafter's offer: the work order is agreed with them at their fee, sent out again
-- with them as its taker, and takes no more offers. Returns the fee, and the other offers (now
-- declined); nil when there is no such offer.
function Board:AcceptOffer(id, sender)
  local post, offer = GetOpenOrder(id), FindOffer(id, sender)
  if not post or not offer then
    return nil
  end
  local others = {}
  for _, other in ipairs(offers[id]) do
    if other ~= offer then
      others[#others + 1] = other
    end
  end
  offers[id] = nil
  post.taker, post.agreedFee = sender, offer.fee
  OwnChanged()
  return offer.fee, others
end

-- Declines a crafter's offer. Returns its fee, or nil when there is no such offer.
function Board:DeclineOffer(id, sender)
  local offer, index = FindOffer(id, sender)
  if not offer then
    return nil
  end
  table.remove(offers[id], index)
  Changed()
  return offer.fee
end

-- Ends the agreement on one of the player's work orders, so it takes offers again. Returns the
-- crafter it was agreed with and the agreed fee, or nil when it was not agreed.
function Board:ReleaseOwnPost(id)
  local post = self:GetOwnPost(id)
  if not post or not post.taker then
    return nil
  end
  local taker, fee = post.taker, post.agreedFee
  post.taker, post.agreedFee = nil, nil
  OwnChanged()
  return taker, fee
end

-- Returns the player's work orders agreed with a crafter.
function Board:GetAgreedPosts()
  local agreed = {}
  for _, post in ipairs(self:GetOwnPosts()) do
    if post.taker then
      agreed[#agreed + 1] = post
    end
  end
  return agreed
end

-- Notes an offer the player sent for a poster's work order.
function Board:NoteSentOffer(poster, id, fee)
  sentOffers[poster] = sentOffers[poster] or {}
  sentOffers[poster][id] = { fee = fee, state = "sent" }
  Changed()
end

-- Returns the player's offer for a poster's work order ({ fee, state }), or nil.
function Board:GetSentOffer(poster, id)
  return sentOffers[poster] and sentOffers[poster][id]
end

-- A poster answered the player's offer (state "accepted" or "declined"); only an answer to an
-- offer the player sent them, at its fee, counts. Returns true when it did.
function Board:AnswerSentOffer(poster, id, fee, state)
  local offer = self:GetSentOffer(poster, id)
  if not offer or offer.fee ~= fee then
    return false
  end
  offer.state = state
  Changed()
  return true
end

-- Returns the recipes the playing character knows of a profession (recipe -> true), or nil before
-- its window has been opened.
function Board:GetKnown(profession)
  local known = ns.GetOwnRecord().known
  return known and known[profession]
end

-- Returns how many recipes of a profession the playing character knows (0 before its window has
-- been opened).
function Board:CountKnown(profession)
  local count = 0
  for _ in pairs(self:GetKnown(profession) or {}) do
    count = count + 1
  end
  return count
end

-- Records the recipes of a profession the playing character knows (recipe -> true); a service of
-- theirs for it is sent again when they changed.
function Board:SetKnown(profession, learned)
  local record = ns.GetOwnRecord()
  record.known = record.known or {}
  local old = record.known[profession] or {}
  local isChanged = false
  for recipe in pairs(learned) do
    isChanged = isChanged or not old[recipe]
  end
  for recipe in pairs(old) do
    isChanged = isChanged or not learned[recipe]
  end
  record.known[profession] = learned
  if not isChanged then
    return
  end
  for _, post in ipairs(record.posts) do
    if post.kind == ns.Protocol.SERVICE and post.profession == profession then
      OwnChanged()
      return
    end
  end
  Changed()
end

-- Adds one recipe the playing character just learned to its profession's known recipes.
function Board:AddKnown(profession, recipe)
  local learned = {}
  for known in pairs(self:GetKnown(profession) or {}) do
    learned[known] = true
  end
  learned[recipe] = true
  self:SetKnown(profession, learned)
end
