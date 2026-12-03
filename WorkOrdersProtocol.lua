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
local MAX_MESSAGE_BYTES = 255
local MAX_NAME_BYTES = 64

-- Message kinds: a poster's digest (its posts' revision and count), a hello from someone who
-- just came online, a query for a poster's posts, one post, and the end of the posts; and,
-- whispered between two players, a crafter's offer for a work order (its fee) and the customer's
-- answer, accepted or declined (the fee answered).
Protocol.DIGEST, Protocol.HELLO, Protocol.QUERY = "D", "H", "Q"
Protocol.POST, Protocol.END = "P", "E"
Protocol.OFFER, Protocol.ACCEPT, Protocol.DECLINE = "F", "A", "X"

-- A post is an order (a customer's) or a service (a crafter's); the materials come from the
-- customer, the crafter, or either (a service), and a "+" after says the materials' cost comes on
-- top of the fee.
Protocol.ORDER, Protocol.SERVICE = "O", "S"
Protocol.CUSTOMER_MATERIALS, Protocol.CRAFTER_MATERIALS = "C", "P"
Protocol.EITHER_MATERIALS, Protocol.PLUS_COST = "B", "+"
local KINDS = { O = true, S = true }
local MATERIALS = { C = true, P = true, B = true, ["C+"] = true, ["P+"] = true, ["B+"] = true }

-- Returns the materials code for who may bring them (at least one) and whether their cost comes
-- on top of the fee.
function Protocol.MaterialsCode(isCustomer, isCrafter, isPlusCost)
  local code = isCustomer and isCrafter and Protocol.EITHER_MATERIALS
    or isCrafter and Protocol.CRAFTER_MATERIALS or Protocol.CUSTOMER_MATERIALS
  return isPlusCost and code .. Protocol.PLUS_COST or code
end

-- Returns who may bring the materials of a code (the customer, the crafter) and whether their
-- cost comes on top of the fee.
function Protocol.ReadMaterials(code)
  local who = code:sub(1, 1)
  return who ~= Protocol.CRAFTER_MATERIALS, who ~= Protocol.CUSTOMER_MATERIALS,
    code:sub(2, 2) == Protocol.PLUS_COST
end

-- The form a work order's taker (the crafter it was agreed with) must have to be sent: version
-- 0.1.2 drops a post whose taker is not "Name-Realm", and with it all of its poster's posts.
local TAKER_PATTERN = "^[^%s|~%-]+%-[^%s|~]+$"

-- True when a name can be sent as a work order's taker.
function Protocol.IsTakerName(name)
  return type(name) == "string" and #name <= MAX_NAME_BYTES and name:match(TAKER_PATTERN) ~= nil
end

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

-- A crafter's offer for one of the customer's work orders (its ID), and the customer's answer:
-- kind Protocol.OFFER, ACCEPT or DECLINE, with the fee offered.
function Protocol.Deal(kind, id, fee)
  return Write(kind, id, fee)
end

-- Returns the work order ID and fee of a split offer or answer, or nil when either is wrong.
function Protocol.ReadDeal(fields)
  if #fields ~= 4 then
    return nil
  end
  local id, fee = ReadNumber(fields[3]), ReadNumber(fields[4])
  if not id or not fee or fee > Protocol.MAX_FEE then
    return nil
  end
  return id, fee
end

-- The letters a list of known recipes is written in, six recipes to a letter (none is a
-- separator or "|"), and each letter's value.
local KNOWN_LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local KNOWN_BITS = 6
local letterValues = {}
for i = 1, #KNOWN_LETTERS do
  letterValues[KNOWN_LETTERS:sub(i, i)] = i - 1
end

-- Writes which of a profession's recipes (its rows in the recipe data, in their order) are known
-- (known: recipe -> true): one bit per recipe, six to a letter.
function Protocol.EncodeKnown(rows, known)
  local letters = {}
  for first = 1, #rows, KNOWN_BITS do
    local value, bitValue = 0, 1
    for i = first, math.min(first + KNOWN_BITS - 1, #rows) do
      if known[rows[i][1]] then
        value = value + bitValue
      end
      bitValue = bitValue * 2
    end
    letters[#letters + 1] = KNOWN_LETTERS:sub(value + 1, value + 1)
  end
  return table.concat(letters)
end

-- Reads known recipes written by EncodeKnown against the same rows; returns the recipe IDs, or
-- nil when the text cannot be theirs (another length, a letter not used).
function Protocol.DecodeKnown(rows, text)
  if #text ~= math.ceil(#rows / KNOWN_BITS) then
    return nil
  end
  local recipes = {}
  for index = 1, #text do
    local value = letterValues[text:sub(index, index)]
    if not value then
      return nil
    end
    local first = (index - 1) * KNOWN_BITS
    for offset = 1, KNOWN_BITS do
      if value % 2 == 1 and rows[first + offset] then
        recipes[#recipes + 1] = rows[first + offset][1]
      end
      value = math.floor(value / 2)
    end
  end
  return recipes
end

-- Writes one of the sender's posts: { id, kind, profession, recipe (0: any), materials, fee,
-- note, taker (a work order's crafter agreed with, when it has a form that can be sent) }; a
-- service also carries the
-- recipes its crafter knows (knownCount: how many recipes the profession has, known: EncodeKnown's
-- text).
function Protocol.Post(revision, post, knownCount, known)
  local taker = Protocol.IsTakerName(post.taker) and post.taker or ""
  if known then
    -- The note gives way, so the message keeps to its 255 bytes with the recipes in it.
    local rest = Write(Protocol.POST, revision, post.id, post.kind, post.profession, post.recipe,
      post.materials, post.fee, taker, "", knownCount, known)
    local note = CutText(Protocol.CleanNote(post.note), math.max(0, MAX_MESSAGE_BYTES - #rest))
    return Write(Protocol.POST, revision, post.id, post.kind, post.profession, post.recipe,
      post.materials, post.fee, taker, note, knownCount, known)
  end
  return Write(Protocol.POST, revision, post.id, post.kind, post.profession, post.recipe,
    post.materials, post.fee, taker, Protocol.CleanNote(post.note))
end

-- Splits a message into fields (into the reused list fields) and returns its kind, or nil for a
-- message of another version or no kind.
function Protocol.Split(text, fields)
  for i = #fields, 1, -1 do
    fields[i] = nil
  end
  if type(text) ~= "string" or #text > MAX_MESSAGE_BYTES then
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
-- professions' skill lines to true; recipeRows(profession) returns its rows in the recipe data.
-- A service's known recipes become post.known (a list of recipe IDs), when the sender's recipe
-- data matches this one's (the same count); otherwise the service shows without them. A work
-- order agreed with a crafter has post.taker.
function Protocol.ReadPost(fields, professions, isRecipe, recipeRows)
  if #fields ~= 11 and #fields ~= 13 then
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
  if taker ~= "" and not Protocol.IsTakerName(taker) then
    return nil
  end
  local known
  if #fields == 13 then
    local count, rows = ReadNumber(fields[12]), recipeRows(profession)
    if kind ~= Protocol.SERVICE or not count then
      return nil
    end
    if count == #rows then
      known = Protocol.DecodeKnown(rows, fields[13])
      if not known then
        return nil
      end
    end
  end
  return { id = id, kind = kind, profession = profession, recipe = recipe,
    materials = materials, fee = fee,
    note = Protocol.CleanNote(fields[11]), known = known,
    taker = taker ~= "" and taker or nil }
end
