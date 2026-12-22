-- "Train all" on the class trainer (off by default): asks once with the count and cost, then
-- buys the spells it named one at a time, each after the trainer's list has updated (the
-- list's indices move after each buy). Never more than the question said: a rank unlocked on
-- the way or a price that went up waits for the next click. With too little gold it asks for
-- what the gold covers, in the trainer's order.
local _, T = ...

-- no TRAINER_UPDATE after a buy by then: the server refused it (or never answered)
local STEP_TIMEOUT = 2
local NAMES_ASKED = 12

local button, running, waitingSince

-- to the copper: T.Coins rounds for the list, a question about gold may not
local function Coins(c)
  local parts = {}
  local function Add(n, unit, colour)
    if n > 0 then parts[#parts + 1] = "|cff" .. colour .. n .. unit .. "|r" end
  end
  Add(math.floor(c / 10000), "g", "ffd700")
  Add(math.floor(c / 100) % 100, "s", "c7c7cf")
  Add(c % 100, "c", "eda55f")
  return #parts > 0 and table.concat(parts, " ") or "|cffeda55f0c|r"
end

local function ClassTrainer()
  if not (ClassTrainerFrame and ClassTrainerFrame:IsShown()) then return false end
  local trade = IsTradeskillTrainer and IsTradeskillTrainer()
  if trade == nil then trade = false end
  if not T.Usable(trade) or trade then return false end
  local kind = C_Trainer and C_Trainer.GetTrainerType and C_Trainer.GetTrainerType()
  return not (Enum.TrainerType and kind == Enum.TrainerType.Pet)
end

-- the available services the list shows now: { index, name, rank, cost }
function T.Trainable()
  local out = {}
  for i = 1, GetNumTrainerServices() or 0 do
    local name, kind = GetTrainerServiceInfo(i)
    if name and kind == "available" then
      local cost, profession = GetTrainerServiceCost(i)
      -- a new profession takes one of your slots: Blizzard asks about each, we never buy it
      if cost and not profession then
        out[#out + 1] = { index = i, name = name, rank = (select(5, GetTrainerServiceInfo(i))), cost = cost }
      end
    end
  end
  return out
end

local function Key(s) return s.name .. "\0" .. (s.rank or "") end

-- what the money covers, in the trainer's order: count, cost, { [key] = cost }
local function Affordable(list)
  local money, n, cost, picked = GetMoney(), 0, 0, {}
  for _, s in ipairs(list) do
    if cost + s.cost <= money then
      n, cost = n + 1, cost + s.cost
      picked[Key(s)] = s.cost
    end
  end
  return n, cost, picked
end

local function Total(list)
  local c = 0
  for _, s in ipairs(list) do c = c + s.cost end
  return c
end

-- the last buy went through: its gold left. Filters fire TRAINER_UPDATE too, so that alone
-- says nothing
local function Count()
  local b = running.buying
  if not b then return true end
  if b.cost > 0 and GetMoney() > b.money - b.cost then return false end
  if b.cost == 0 then
    for _, s in ipairs(T.Trainable()) do
      if Key(s) == b.key then return false end
    end
  end
  running.bought, running.spent, running.buying = running.bought + 1, running.spent + b.cost, nil
  return true
end

local function Stop(note)
  if not running then return end
  Count()
  local n, spent = running.bought, running.spent
  running, waitingSince = nil, nil
  T.Print(("trained %d spell%s for %s%s"):format(n, n == 1 and "" or "s", Coins(spent),
    note and (" - " .. note) or ""))
  T.UpdateTrainAll()
end

local function Step()
  if not running or waitingSince then return end
  if not ClassTrainer() then return Stop("trainer closed") end
  if InCombatLockdown() then return Stop("in combat") end
  local money, list = GetMoney(), T.Trainable()
  local short = false
  for _, s in ipairs(list) do
    local asked = running.asked[Key(s)]
    if asked and s.cost <= asked and s.cost <= money then
      running.asked[Key(s)] = nil
      running.buying = { key = Key(s), cost = s.cost, money = money }
      waitingSince, running.updated = GetTime(), nil
      BuyTrainerService(s.index)
      return
    end
    short = short or s.cost > money
  end
  local note = #list > 0 and ("%d left"):format(#list) or nil
  Stop(note and short and note .. ", not enough gold" or note)
end

-- asked: the spells and prices the player said yes to
function T.TrainAll(asked)
  if running or not asked or InCombatLockdown() then return end
  running = { bought = 0, spent = 0, asked = asked }
  Step()
end

StaticPopupDialogs.MEIOTRAINERCOMPARE_TRAIN_ALL = {
  text = "%s",
  button1 = ACCEPT or "Accept",
  button2 = CANCEL or "Cancel",
  OnAccept = function(_, asked) T.TrainAll(asked) end,
  timeout = 0,
  whileDead = false,
  hideOnEscape = true,
}

-- "Fear (Rank 2), Shadow Bolt (Rank 5)": the picked ones, as the question names them
local function Names(list, picked)
  local names, more = {}, 0
  for _, s in ipairs(list) do
    if picked[Key(s)] then
      if #names < NAMES_ASKED then
        names[#names + 1] = s.name .. (s.rank and s.rank ~= "" and (" (" .. s.rank .. ")") or "")
      else
        more = more + 1
      end
    end
  end
  return table.concat(names, ", ") .. (more > 0 and (" and %d more"):format(more) or "")
end

function T.AskTrainAll()
  local list = T.Trainable()
  if #list == 0 then return end
  local n, cost, picked = Affordable(list)
  local text
  if n == #list then
    text = ("Train %d spell%s for %s?"):format(n, n == 1 and "" or "s", Coins(cost))
  elseif n > 0 then
    text = ("Train %d of %d spells for %s?\nAll %d cost %s."):format(n, #list, Coins(cost),
      #list, Coins(Total(list)))
  else
    return T.Print(("not enough gold: the cheapest of %d spells costs more than you have")
      :format(#list))
  end
  text = text .. "\n\n" .. Names(list, picked)
  StaticPopup_Show("MEIOTRAINERCOMPARE_TRAIN_ALL", text, nil, picked)
end

function T.UpdateTrainAll()
  if not button then return end
  local show = T.Option("trainall") and ClassTrainer()
  button:SetShown(show and true or false)
  if not show then return end
  local list = T.Trainable()
  button:SetText(running and "Training..." or ("Train all (%d)"):format(#list))
  button:SetEnabled(not running and #list > 0)
end

local function Create()
  if button or not ClassTrainerFrame then return end
  button = CreateFrame("Button", "MeioTrainerCompareTrainAllButton", ClassTrainerFrame,
    "UIPanelButtonTemplate")
  button:SetSize(110, 20)
  -- bottom bar, beside Blizzard's own Train button (the top is full: All spells, filter)
  local train = ClassTrainerFrame.TrainButton or _G.ClassTrainerTrainButton
  if train then
    button:SetPoint("RIGHT", train, "LEFT", -4, 0)
  else
    button:SetPoint("BOTTOMRIGHT", ClassTrainerFrame, "BOTTOMRIGHT", -90, 4)
  end
  button:SetScript("OnClick", T.AskTrainAll)
  button:SetScript("OnEnter", function(self)
    local list = T.Trainable()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Train all")
    GameTooltip:AddLine("Every spell you can train here now, after one question.", 1, 1, 1, true)
    if #list > 0 then
      GameTooltip:AddDoubleLine("Cost", Coins(Total(list)), NORMAL_FONT_COLOR.r,
        NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, 1, 1, 1)
    end
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)
  ClassTrainerFrame:HookScript("OnShow", function() T.UpdateTrainAll() end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("TRAINER_SHOW")
events:RegisterEvent("TRAINER_UPDATE")
events:RegisterEvent("TRAINER_CLOSED")
events:RegisterEvent("PLAYER_MONEY")
events:SetScript("OnEvent", function(_, event)
  if event == "TRAINER_SHOW" then
    pcall(Create)
    -- Blizzard's trainer window can load and show after our handler
    C_Timer.After(0, function() pcall(Create) T.UpdateTrainAll() end)
  end
  if event == "TRAINER_CLOSED" then
    StaticPopup_Hide("MEIOTRAINERCOMPARE_TRAIN_ALL")
    if running then Stop("trainer closed") end
    return
  end
  -- the gold and the list arrive in either order
  if running and event == "TRAINER_UPDATE" then running.updated = true end
  if running and waitingSince and running.updated and Count() then
    waitingSince, running.updated = nil, nil
    -- the list redraws on the same update; buy the next one just after
    C_Timer.After(0.2, Step)
  end
  T.UpdateTrainAll()
end)
events:SetScript("OnUpdate", function()
  if running and waitingSince and GetTime() - waitingSince > STEP_TIMEOUT then
    Stop("the trainer stopped answering")
  end
end)
