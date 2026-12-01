local addonName, ns = ...

local GetTime = GetTime

-- What the board knows: the posts of the players heard from (held while their digests keep
-- coming, so a poster who logs off drops out), the playing character's own posts (saved), who
-- has claimed each of them, and the claims the player has made on others' posts.
local Board = {}
ns.Board = Board

-- A poster whose digest has not come for this long (seconds) is taken to be offline; digests
-- come every DIGEST_SECONDS (WorkOrdersComms.lua). The most posters held, and claimants per post.
Board.OFFLINE_SECONDS = 720
local MAX_POSTERS = 500
local MAX_CLAIMANTS = 10

-- Sender "Name-Realm" -> { revision, seenAt, posts, pending (posts being received),
-- pendingRevision, askedAt }.
local posters = {}
local posterCount = 0
-- Own post ID -> { [claimant] = true }, this session.
local claimsOnOwn = {}
-- "Sender#postID" -> "waiting", "accepted" or "declined": the player's claims, this session.
local ownClaims = {}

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

-- Removes one of the player's posts (done, or no longer wanted).
function Board:RemoveOwnPost(id)
  local posts = self:GetOwnPosts()
  for i = #posts, 1, -1 do
    if posts[i].id == id then
      table.remove(posts, i)
    end
  end
  claimsOnOwn[id] = nil
  OwnChanged()
end

-- Gives one of the player's posts to a claimant (nil: back to no one), shown to everyone.
function Board:SetTaker(id, taker)
  local post = self:GetOwnPost(id)
  if post then
    post.taker = taker
    OwnChanged()
  end
end

-- Notes a claim on one of the player's posts. Returns the post when the claim is new.
function Board:AddClaim(id, claimant)
  local post = self:GetOwnPost(id)
  if not post then
    return nil
  end
  local claims = claimsOnOwn[id]
  if not claims then
    claims = {}
    claimsOnOwn[id] = claims
  end
  if claims[claimant] then
    return nil
  end
  local count = 0
  for _ in pairs(claims) do
    count = count + 1
  end
  if count >= MAX_CLAIMANTS then
    return nil
  end
  claims[claimant] = true
  Changed()
  return post
end

-- Returns the claimants of one of the player's posts (name -> true), or nil.
function Board:GetClaims(id)
  return claimsOnOwn[id]
end

-- Returns, and sets, the state of the player's claim on a sender's post.
function Board:GetOwnClaim(sender, id)
  return ownClaims[sender .. "#" .. id]
end

function Board:SetOwnClaim(sender, id, state)
  ownClaims[sender .. "#" .. id] = state
  Changed()
end
