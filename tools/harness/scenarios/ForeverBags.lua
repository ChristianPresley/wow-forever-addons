-- What Forever Bags does, with checks. T is the test table of the driver (see driver.lua).
local T = ...
local H, ns, expect = T.H, T.ns, T.expect

-- The store: the bags of the character after login.
T.advance(2)
local me = ForeverBagsDB.characters["Tester-TestRealm"]
expect(me ~= nil and me.name == "Tester" and me.class == "WARRIOR" and me.level == 20, "the character is stored under its name and realm")
expect(me.bags[2589] == 32 and me.bags[769] == 8 and me.bags[117] == 5, "the bags are counted: 32 Linen Cloth in two stacks")
expect(me.equipped[2211] == 1, "the equipped item is counted")
expect(me.money == 123456, "the gold is stored")
expect(me.bankSeen == nil and next(me.bank) == nil, "the bank is not stored before a visit to a banker")

local owners, shared, total = ns.Owners(2589)
expect(#owners == 1 and owners[1].isMe and owners[1].bags == 32 and total == 32 and shared == 0, "one owner of Linen Cloth: this character, 32 in the bags")
-- The shield is in the bags and on the body.
local _, _, shields = ns.Owners(2211)
expect(shields == 2, "the shield counts in the bags and equipped")

-- Another character, as after a login with it.
ForeverBagsDB.characters["Alt-TestRealm"] = { name = "Alt", realm = "TestRealm", class = "MAGE", level = 12, money = 500, bags = { [2589] = 8 }, bank = { [2589] = 40 }, equipped = {}, bankSeen = 1 }
local lines, _, all = ns.OwnerLines(2589)
expect(#lines == 2 and all == 80, "two characters own 80 Linen Cloth")
expect(lines[1].isMe and lines[2].name == "Alt" and lines[2].text == "48 (bags 8, bank 40)", "the line of the other character: " .. tostring(lines[2] and lines[2].text))
-- The tooltip of an item: a line for each owner, the shared bank, and the total of all.
local function tooltipOf(itemID)
  local seen = {}
  ns.AddOwnerLines({ AddDoubleLine = function(_, left, right) seen[#seen + 1] = left .. ": " .. tostring(right) end }, itemID)
  return table.concat(seen, " | ")
end
ForeverBagsDB.accountBank[2589] = 5
expect(tooltipOf(2589) == "Tester: 32 (bags 32) | Alt: 48 (bags 8, bank 40) | Shared bank: 5 | Owned in total: 85", "the tooltip names each owner, the shared bank and the total, got " .. tooltipOf(2589))
ns.SetOption("tooltipAlts", false)
expect(tooltipOf(2589) == "Tester: 32 (bags 32)", "without the other characters the tooltip has this character alone and no total, got " .. tooltipOf(2589))
ns.SetOption("tooltipCounts", false)
expect(tooltipOf(2589) == "", "with both options off the tooltip gets no line")
ns.SetOption("tooltipAlts", true)
ns.SetOption("tooltipCounts", true)
ForeverBagsDB.accountBank[2589] = nil
-- Mail: the items attached to mail count, in the list and the tooltip.
ForeverBagsDB.characters["Alt-TestRealm"].mail = { [2589] = 4 }
lines = ns.OwnerLines(2589)
expect(lines[2].text == "52 (bags 8, bank 40, mail 4)", "the mail of the other character counts, got " .. tostring(lines[2].text))
ForeverBagsDB.characters["Alt-TestRealm"].mail = nil
T.fire("MAIL_SHOW")
T.advance(1)
expect(me.mailSeen ~= nil and type(me.mail) == "table" and next(me.mail) == nil, "the open mailbox is read: the invoice of the stand-in has no items")
T.fire("MAIL_CLOSED")
T.advance(1)
-- A mail with 4 Linen Cloth attached: this scenario gives the one mail of the stand-in an item
-- for a moment (the shared stand-in has none), and puts the game's functions back after.
local header, inboxItem = GetInboxHeaderInfo, GetInboxItem
GetInboxHeaderInfo = function(index)
  return nil, nil, "Alt", "Cloth", 0, 0, 29.5, 1, false
end
GetInboxItem = function(index, attachment)
  if index == 1 and attachment == 1 then
    return "Linen Cloth", 2589, 132889, 4, 1, true, false
  end
end
T.fire("MAIL_SHOW")
T.advance(1)
T.fire("MAIL_CLOSED")
T.advance(1)
GetInboxHeaderInfo, GetInboxItem = header, inboxItem
expect(me.mail[2589] == 4, "the 4 Linen Cloth attached to a mail are counted, got " .. tostring(me.mail[2589]))
me.mail = {}
-- Auctions: the answer of the auction house about the auctions of this character is read.
T.fire("OWNED_AUCTIONS_UPDATED")
T.advance(1)
expect(me.auctions[2589] == 5, "the 5 Linen Cloth for sale at the auction house are counted, got " .. tostring(me.auctions[2589]))
lines = ns.OwnerLines(2589)
expect(lines[1].text == "37 (bags 32, auctions 5)", "the line of this character names the auctions, got " .. tostring(lines[1].text))
me.auctions = {}
T.slash("/fbags", "count " .. H.itemLink(2589))
T.slash("/fbags", "characters")
expect(T.printed("Gold of all characters"), "/fbags characters prints the gold of all characters")

-- The bag key opens this window. The functions of the game stay the game's own and run too (the
-- driver fails an addon that puts its own function in their place): the addon follows them.
expect(ns.GetOption("replaceBags") == true, "the bag window is replaced by default")
local before = H.gameBags
ToggleAllBags()
expect(H.gameBags > before, "the bag key runs the function of the game")
expect(ForeverBagsWindow ~= nil and ForeverBagsWindow:IsShown(), "the bag key opens the Forever Bags window")
T.advance(0.1)
ToggleAllBags()
expect(not ForeverBagsWindow:IsShown(), "the bag key again closes the window")
T.advance(0.1)
-- A vendor opens the bags and closes them.
OpenAllBags()
expect(ForeverBagsWindow:IsShown(), "OpenAllBags opens the window")
T.advance(0.1)
CloseAllBags()
expect(not ForeverBagsWindow:IsShown(), "CloseAllBags closes the window")
T.advance(0.1)
-- The close button closes the bags of the game too: they are open out of sight, and Escape
-- would close them and do nothing that the player sees.
ToggleAllBags()
T.advance(0.1)
H.click(ForeverBagsWindow.close)
expect(not ForeverBagsWindow:IsShown() and H.gameBagsOpen == false, "the close button closes the window and the bags of the game")
expect(H.pressEscape() == true, "after the close button, Escape opens the game menu")
T.advance(0.1)
-- Escape closes the window, and the bag key opens it again.
ToggleAllBags()
T.advance(0.1)
expect(H.pressEscape() == false and not ForeverBagsWindow:IsShown(), "Escape closes the window")
T.advance(0.1)
ToggleAllBags()
expect(ForeverBagsWindow:IsShown(), "after Escape the bag key opens the window again")
T.advance(0.1)
-- A vendor that closes does not close bags that the player opened: the game does nothing then.
local vendor = CreateFrame("Frame", "ScenarioVendor", UIParent)
CloseAllBags(vendor)
expect(ForeverBagsWindow:IsShown(), "a vendor that did not open the bags does not close the window")
T.advance(0.1)
ToggleAllBags()
expect(not ForeverBagsWindow:IsShown(), "the bag key closes the window after that")
T.advance(0.1)
-- A vendor that opened the bags closes them.
OpenAllBags(vendor)
expect(ForeverBagsWindow:IsShown(), "a vendor opens the window")
T.advance(0.1)
CloseAllBags(vendor)
expect(not ForeverBagsWindow:IsShown(), "the vendor that opened the bags closes the window")
T.advance(0.1)
-- Where the game does not allow the bags, the key does nothing, and the window stays closed.
T.world.bagsRefused = true
ToggleAllBags()
expect(not ForeverBagsWindow:IsShown(), "the game refuses the bags: the window stays closed")
T.world.bagsRefused = false
T.advance(0.1)
-- The window opened by /fbags closes with the bag key.
T.slash("/fbags", "")
expect(ForeverBagsWindow:IsShown(), "/fbags opens the window")
T.advance(0.1)
ToggleAllBags()
expect(not ForeverBagsWindow:IsShown() and H.gameBagsOpen == false, "the bag key closes a window that /fbags opened")
T.advance(0.1)
-- A bag of the bank stays with the game.
ToggleBag(7)
expect(not ForeverBagsWindow:IsShown(), "a bank bag does not open the window")
expect(ContainerFrame1:IsVisible(), "the game's window of a bank bag is on the screen, not hidden with the bags of the character")
ToggleBag(7)
expect(not ContainerFrameCombinedBags:IsVisible(), "the game's window of the bags of the character stays out of sight")
T.advance(0.1)
-- With the option off, the bag key leaves the window alone.
ns.SetOption("replaceBags", false)
ToggleAllBags()
expect(not ForeverBagsWindow:IsShown(), "with the option off, the bag key does not open the window")
T.advance(0.1)
ns.SetOption("replaceBags", true)

-- Categories. A quest item has any of the signs of the game: the mark of the slot, the item
-- class Quest, the bind type, or a quest of the log that names it. A quest item whose tooltip
-- says "Soulbound" and not "Quest Item" (the book) is one too.
expect(ns.CategoryOf(1, 3) == "quest", "Gnoll Paw (\"Quest Item\" in the tooltip) is a quest item, got " .. tostring(ns.CategoryOf(1, 3)))
expect(ns.CategoryOf(1, 4) == "quest", "the soulbound book of the item class Quest is a quest item, got " .. tostring(ns.CategoryOf(1, 4)))
-- An item of another class that an objective of a quest names is a quest item while it does.
-- The default world has the set "Tank" with Linen Cloth: these checks are without sets.
T.world.equipmentSets = {}
expect(ns.CategoryOf(0, 2) == "trade", "Linen Cloth is a trade good while no quest asks for it")
T.world.questItems = true
T.fire("QUEST_LOG_UPDATE")
expect(ns.CategoryOf(0, 2) == "quest", "Linen Cloth is a quest item while a quest of the log asks for it (\"8/8 Linen Cloth\"), got " .. tostring(ns.CategoryOf(0, 2)))
T.world.questItems = nil
T.fire("QUEST_LOG_UPDATE")
expect(ns.CategoryOf(0, 2) == "trade", "and a trade good again when the quest is gone")
expect(ns.CategoryOf(1, 1) == "trade" and ns.CategoryOf(0, 3) == "consumables", "meat is a trade good and jerky a consumable")
expect(ns.CategoryOf(0, 4) == nil, "an empty slot has no category")
expect(ns.CategoryOf(0, 5) == "junk", "the grey shield is junk")
-- A gem (item class 3) is with the equipment, not with the trade goods.
expect(ns.CategoryOf(0, 6) == "equipment", "the gem is equipment, got " .. tostring(ns.CategoryOf(0, 6)))

-- Equipment sets: an item of a set is in the group of its set, after the quest items.
T.world.equipmentSets = { { id = 1, name = "Tank", icon = 133, items = { 2589 } } }
expect(ns.CategoryOf(0, 2) == "set:1", "Linen Cloth is in the set Tank, got " .. tostring(ns.CategoryOf(0, 2)))
expect(ns.CategoryOf(0, 3) == "consumables", "jerky is in no set and stays a consumable")
T.world.questItems = true
T.fire("QUEST_LOG_UPDATE")
expect(ns.CategoryOf(0, 2) == "quest", "a quest item stays a quest item while it is in a set, got " .. tostring(ns.CategoryOf(0, 2)))
T.world.questItems = nil
T.fire("QUEST_LOG_UPDATE")
T.world.equipmentSets = {}
expect(ns.CategoryOf(0, 2) == "trade", "without the set Linen Cloth is a trade good again")

-- Junk: an item marked as junk counts as junk, and a vendor buys the junk.
T.slash("/fbags", "junk " .. H.itemLink(2589))
expect(ns.IsMarkedJunk(2589) and ns.CategoryOf(0, 2) == "junk", "/fbags junk marks Linen Cloth as junk")
expect(ns.SellJunk() == 0, "away from a vendor nothing is sold")
T.fire("MERCHANT_SHOW")
local sold, copper = ns.SellJunk()
expect(sold == 3 and copper == 7 + 13 * 32, "at a vendor the shield and both stacks of Linen Cloth are sold, got " .. sold .. " for " .. copper)
T.slash("/fbags", "junk 2589")
expect(not ns.IsMarkedJunk(2589) and ns.CategoryOf(0, 2) == "trade", "/fbags junk again takes the mark away")
sold = ns.SellJunk()
expect(sold == 1, "without the mark only the shield is sold, got " .. sold)
T.slash("/fbags", "")
T.advance(1)
expect(ForeverBagsWindow.sell:IsShown(), "at a vendor the window has the Sell junk button")
T.fire("MERCHANT_CLOSED")
T.advance(1)
expect(not ForeverBagsWindow.sell:IsShown(), "away from a vendor the button is gone")
-- Groups of the player's own: an item by its link, or each item with a word in its name.
T.slash("/fbags", "group Cooking " .. H.itemLink(769))
T.slash("/fbags", "group Cooking jerky")
expect(ns.CategoryOf(1, 1) == "group:1" and ns.CategoryOf(0, 3) == "group:1", "the meat (by its link) and the jerky (by the word) are in the group Cooking")
expect(ns.CategoryOf(0, 2) == "trade", "an item that no rule names keeps its group")
T.slash("/fbags", "")
T.advance(1)
T.slash("/fbags", "groups")
expect(T.printed("Cooking: 1 item, words: jerky"), "/fbags groups lists the group with its rules")
T.slash("/fbags", "ungroup cooking")
expect(#ns.Groups() == 0 and ns.CategoryOf(1, 1) == "trade", "/fbags ungroup deletes the group, in any letter case")
T.slash("/fbags", "")
T.slash("/fbags", "ilvl")
expect(ns.GetOption("itemLevel") == false, "/fbags ilvl turns the item level off")
T.slash("/fbags", "ilvl")
T.slash("/fbags", "")

-- The Hearthstone has its own button at the top of the window, in both views.
T.slash("/fbags", "")
T.advance(1)
local stone = ForeverBagsWindow.hearthstone
expect(stone ~= nil and stone:IsShown() and stone:GetID() == 1 and stone:GetParent():GetID() == 0, "the Hearthstone (bag 0, slot 1) has its own button")
expect(stone ~= nil and select(2, stone:GetPoint(1)) == ForeverBagsWindow, "the button of the Hearthstone is at the top of the window, not in the grid")
ns.SetOption("groupBy", "none")
T.advance(1)
expect(ForeverBagsWindow.hearthstone == stone, "in the order of the bags the Hearthstone keeps its button")
ns.SetOption("groupBy", "category")
-- The window: by category and in bag order, and the search.
T.slash("/fbags", "")
ns.SetOption("groupBy", "none")
ns.SetOption("groupBy", "category")
T.slash("/fbags", "find linen")
T.advance(1)
T.slash("/fbags", "sort")
expect(H.count("sort bags") == 1, "/fbags sort asks the game to sort the bags")

-- The list of all characters, and forgetting one.
T.slash("/fbags", "all")
T.advance(2)
expect(ns.Forget("Tester-TestRealm") == false, "the character that is logged in cannot be forgotten")
expect(ns.Forget("Nobody-TestRealm") == false, "a character that is not stored cannot be forgotten")
expect(ns.Forget("alt-testrealm") == true and ForeverBagsDB.characters["Alt-TestRealm"] == nil, "another character is forgotten, with its name in any letter case")

-- The bank that all characters share. While another character has it open the game says that
-- its tabs are empty: the counts that are known stay.
ForeverBagsDB.accountBank = { [2589] = 7 }
T.world.bankLocked = true
T.fire("BANKFRAME_OPENED")
T.advance(1)
expect(ns.SharedBankReadable() == false and ForeverBagsDB.accountBank[2589] == 7, "a locked shared bank keeps the counts that are known")
T.world.bankLocked = nil
T.fire("BAG_UPDATE_DELAYED")
T.advance(1)
expect(ns.SharedBankReadable() == true and ForeverBagsDB.accountBank[2589] == nil, "a shared bank that can be read is counted again")
-- The same for the bank of the character: while the game does not show it, its counts stay.
local tester = ForeverBagsDB.characters["Tester-TestRealm"]
T.world.bankHidden = true
tester.bank = { [1] = 9 }
T.fire("BAG_UPDATE_DELAYED")
T.advance(1)
expect(tester.bank[1] == 9, "a bank of the character that the game does not show keeps the counts that are known")
T.world.bankHidden = nil
T.fire("BAG_UPDATE_DELAYED")
T.advance(1)
expect(tester.bank[1] == nil, "a bank of the character that can be read is counted again")
T.fire("BANKFRAME_CLOSED")
T.advance(1)

-- A record under the empty realm ("Tester-") is merged into the record of the realm, and the newer
-- record decides. The bank is kept from the record that saw it last.
ForeverBagsDB.characters["Tester-"] = { name = "Tester", realm = "", class = "WARRIOR", level = 25, money = 1, updated = 9e9,
  bags = { [2589] = 5 }, bank = { [1] = 9 }, equipped = {}, bankSeen = 9e9 }
expect(ns.MigrateOwnRecord() == true, "the record under the empty realm is moved")
local moved = ForeverBagsDB.characters["Tester-TestRealm"]
expect(ForeverBagsDB.characters["Tester-"] == nil and moved.realm == "TestRealm", "the empty-realm record is gone and the record has the realm")
expect(moved.level == 25 and moved.bags[2589] == 5, "the newer record decides the level and the bags")
expect(moved.bank[1] == 9 and moved.bankSeen == 9e9, "the bank that was seen last is kept, here the one of the empty realm")
expect(ns.MigrateOwnRecord() == false, "a second migration has nothing to move")

-- The game gives an empty realm: the key of this character stays the same, and no record is made
-- under the empty realm.
T.world.realmEmpty = true
T.fire("BAG_UPDATE_DELAYED")
T.advance(1)
expect(ns.RealmName() == "TestRealm" and ns.CharacterKey() == "Tester-TestRealm", "with an empty realm the realm stored for this character is used, got " .. ns.CharacterKey())
-- The single realm of the stored records: nothing is guessed between two realms.
expect(ns.SingleStoredRealm() == "TestRealm", "the stored records have one realm, got " .. tostring(ns.SingleStoredRealm()))
ForeverBagsDB.characters["Other-OtherRealm"] = { name = "Other", realm = "OtherRealm", money = 0, bags = {}, bank = {}, equipped = {} }
expect(ns.SingleStoredRealm() == nil, "two realms among the stored records: no single realm is taken")
ForeverBagsDB.characters["Other-OtherRealm"] = nil
expect(ForeverBagsDB.characters["Tester-"] == nil and ns.Me() == ForeverBagsDB.characters["Tester-TestRealm"], "no record is made under the empty realm, and the record is the same")
T.world.realmEmpty = nil
T.fire("BAG_UPDATE_DELAYED")
T.advance(1)
expect(ns.RealmName() == "TestRealm", "when the realm comes back it is read again")
