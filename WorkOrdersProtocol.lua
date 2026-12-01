local addonName, ns = ...

-- The messages work orders travel in between players' addons, written and read here only. Every
-- message is one line, "<version>~<kind>~<fields...>", at most 255 bytes, and everything read is
-- treated as hostile: a field that is not what it must be drops the whole message. Who sent a
-- message is what the game reports, never a field of it.
local Protocol = {}
ns.Protocol = Protocol

Protocol.PREFIX = "JukaWO"
Protocol.VERSION = "1"
local SEPARATOR = "~"
-- Longest note, in bytes; the most posts one player may have; the highest fee (copper:
-- 100,000 gold); the highest number in a field.
Protocol.MAX_NOTE_BYTES = 120
Protocol.MAX_POSTS = 10
Protocol.MAX_FEE = 100000 * 10000
local MAX_NUMBER = 2147483647
local MAX_NAME_BYTES = 64

-- Message kinds: a poster's digest (its posts' revision and count), a hello from someone who
-- just came online, a query for a poster's posts, one post, the end of the posts, a claim of a
-- post (an order taken or a service asked for), and the poster's answer to it.
Protocol.DIGEST, Protocol.HELLO, Protocol.QUERY = "D", "H", "Q"
Protocol.POST, Protocol.END = "P", "E"
Protocol.CLAIM, Protocol.ANSWER = "C", "A"

-- A post is an order (a customer's) or a service (a crafter's); the materials come from the
-- customer or the crafter.
Protocol.ORDER, Protocol.SERVICE = "O", "S"
Protocol.CUSTOMER_MATERIALS, Protocol.CRAFTER_MATERIALS = "C", "P"
local KINDS = { O = true, S = true }
local MATERIALS = { C = true, P = true }

-- Returns text cut to at most maxBytes without splitting a character.
local function CutText(text, maxBytes)
  if #text <= maxBytes then
    return text
  end
  text = text:sub(1, maxBytes)
  -- Drop a character the cut left unfinished: its lead byte and any continuation bytes.
  return (text:gsub("[\192-\255][\128-\191]*$", ""))
end

-- Returns a note fit to send and show: no separator, no control characters and no "|" (which
-- would start a link, colour or texture), at most Protocol.MAX_NOTE_BYTES.
function Protocol.CleanNote(text)
  local clean = (text or ""):gsub("[|~%c]", "")
  return CutText(clean, Protocol.MAX_NOTE_BYTES)
end

-- Returns a whole number field read from text, or nil when it is not one within 0..MAX_NUMBER.
local function ReadNumber(text)
  if not text or not text:match("^%d+$") or #text > 10 then
    return nil
  end
  local number = tonumber(text)
  return number <= MAX_NUMBER and number or nil
end

-- Writes a message from its kind and fields.
local function Write(kind, ...)
  return table.concat({ Protocol.VERSION, kind, ... }, SEPARATOR)
end

function Protocol.Digest(revision, count)
  return Write(Protocol.DIGEST, revision, count)
end

function Protocol.Hello()
  return Write(Protocol.HELLO)
end

function Protocol.Query(revision)
  return Write(Protocol.QUERY, revision)
end

function Protocol.End(revision, count)
  return Write(Protocol.END, revision, count)
end

function Protocol.Claim(id)
  return Write(Protocol.CLAIM, id)
end

function Protocol.Answer(id, isAccepted)
  return Write(Protocol.ANSWER, id, isAccepted and "1" or "0")
end

-- Writes one of the sender's posts: { id, kind, profession, recipe (0: any), materials, fee,
-- taker (who it was given to, "" for no one), note }.
function Protocol.Post(revision, post)
  return Write(Protocol.POST, revision, post.id, post.kind, post.profession, post.recipe,
    post.materials, post.fee, post.taker or "", Protocol.CleanNote(post.note))
end

-- Splits a message into fields (into the reused list fields) and returns its kind, or nil for a
-- message of another version or no kind.
function Protocol.Split(text, fields)
  for i = #fields, 1, -1 do
    fields[i] = nil
  end
  if type(text) ~= "string" or #text > 255 then
    return nil
  end
  for field in (text .. SEPARATOR):gmatch("(.-)" .. SEPARATOR) do
    fields[#fields + 1] = field
  end
  if fields[1] ~= Protocol.VERSION or not fields[2] then
    return nil
  end
  return fields[2]
end

-- Returns the number in a split message's field (3 is the first after the kind), or nil.
function Protocol.Number(fields, index)
  return ReadNumber(fields[index])
end

-- Returns a post read from a split POST message, or nil when any field is wrong. isRecipe(
-- profession, recipe) says whether a recipe is one of that profession's; professions maps the
-- professions' skill lines to true.
function Protocol.ReadPost(fields, professions, isRecipe)
  if #fields ~= 11 then
    return nil
  end
  local id, profession = ReadNumber(fields[4]), ReadNumber(fields[6])
  local recipe, fee = ReadNumber(fields[7]), ReadNumber(fields[9])
  local kind, materials, taker = fields[5], fields[8], fields[10]
  if not id or not KINDS[kind] or not profession or not professions[profession] or not recipe
      or not MATERIALS[materials] or not fee or fee > Protocol.MAX_FEE then
    return nil
  end
  -- An order names its recipe; a service may offer the whole profession (0).
  if (recipe ~= 0 or kind == Protocol.ORDER) and not isRecipe(profession, recipe) then
    return nil
  end
  if taker ~= "" and (#taker > MAX_NAME_BYTES or not taker:match("^[^%s|~%-]+%-[^%s|~]+$")) then
    return nil
  end
  return { id = id, kind = kind, profession = profession, recipe = recipe,
    materials = materials, fee = fee, taker = taker ~= "" and taker or nil,
    note = Protocol.CleanNote(fields[11]) }
end
