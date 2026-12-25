local config = require 'config.server'
local allowedVehicles = require 'server.vehicles'
local financeStorage = require 'server.storage'

---@param vehicle string Vehicle model name to check if allowed for purchase/testdrive/etc.
---@param shop string? Shop name to check if vehicle is allowed in that shop
---@return boolean
function CheckVehicleList(vehicle, shop)
    for i = 1, allowedVehicles.count do
        local allowedVeh = allowedVehicles.vehicles[i]
        if allowedVeh.model == vehicle and (not shop or allowedVeh.shopType == shop) then
            return true
        end
    end

    return false
end

local shops = require 'config.shared'.shops
local shopZones = {}

---@param source number
---@return string?
function GetShopZone(source)
    local coords = GetEntityCoords(GetPlayerPed(source))
    for i = 1, #shopZones do
        local zone = shopZones[i]
        if zone:contains(coords) then
            return zone.name
        end
    end
end

-- Create shop zones for point checking
CreateThread(function()
    for shopName, shop in pairs(shops) do
        shopZones[#shopZones + 1] = lib.zones.poly({
            name = shopName,
            points = shop.zone.shape,
            thickness = 5,
        })

        for i = 1, #shop.showroomVehicles do
            local vehicle = shop.showroomVehicles[i]

            if not CheckVehicleList(vehicle.vehicle, shopName) then
                lib.print.warn(('Vehicle "%s" is a showroom vehicle for shop "%s" but is not allowed to be bought there'):format(vehicle.vehicle, shopName))
            end
        end
    end
end)

---@param price number
---@param cash number
---@param bank number
---@return 'cash'|'bank'|nil
function FindChargeableCurrencyType(price, cash, bank)
    if cash >= price then
        return 'cash'
    elseif bank >= price then
        return 'bank'
    else
        return
    end
end

---@param src number
---@param amount number
---@param reason string?
---@return boolean success if money was removed
---@return 'cash'|'bank'? currencyType
function RemoveMoney(src, amount, reason)
    local player = exports.qbx_core:GetPlayer(src)
    local cash = player.PlayerData.money.cash
    local bank = player.PlayerData.money.bank
    local currencyType = FindChargeableCurrencyType(amount, cash, bank)

    if not currencyType then
        exports.qbx_core:Notify(src, locale('error.notenoughmoney'), 'error')
        return false
    end

    return config.removePlayerFunds(player, currencyType, amount, reason), currencyType
end

---Pays a character, even if they left the server in the meantime.
---@param citizenid string
---@param currencyType 'cash'|'bank'
---@param amount number
---@param reason string?
---@return boolean success
function PayCharacter(citizenid, currencyType, amount, reason)
    local player = exports.qbx_core:GetPlayerByCitizenId(citizenid)
    if not player then
        -- Core may still be saving the balance from before this payment
        Wait(1000)
        player = exports.qbx_core:GetPlayerByCitizenId(citizenid)
    end

    local isPaid, result
    if player then
        local balance = player.PlayerData.money[currencyType]
        isPaid, result = pcall(config.addPlayerFunds, player, currencyType, amount, reason)
        if isPaid then
            isPaid = result ~= false
        else
            -- A custom function can still fail after it has added the money
            player = exports.qbx_core:GetPlayerByCitizenId(citizenid)
            isPaid = player and player.PlayerData.money[currencyType] >= balance + amount
            if isPaid then lib.print.error(('Paid $%s (%s) to character %s for %s, but addPlayerFunds failed afterwards: %s'):format(amount, currencyType, citizenid, reason, result)) end
        end
    else
        isPaid = financeStorage.addOfflineMoney(citizenid, currencyType, amount)
    end

    if not isPaid then
        lib.print.error(('Could not pay $%s (%s) to character %s for %s: %s'):format(amount, currencyType, citizenid, reason, result or 'refused'))
        return false
    end

    if player then exports.qbx_core:Save(player.PlayerData.source) end
    return true
end

---@param spawns vector4[]
---@return vector4 | nil
function GetClearSpawnArea(spawns)
    for i = 1, #spawns do
        local spawn = spawns[i]

        if #lib.getNearbyVehicles(spawn.xyz) == 0 then
            return spawn
        end
    end
end

---@param src number
---@param data {coords: vector4, vehicleId?: number, modelName: string, plate?: string, props?: {plate: string}}
---@return number|nil
function SpawnVehicle(src, data)
    local coords, vehicleId = data.coords, data.vehicleId
    local newVehicle = vehicleId and exports.qbx_vehicles:GetPlayerVehicle(vehicleId) or data
    if not newVehicle then return end

    local plate = newVehicle.plate or newVehicle.props.plate

    local success, netId, vehicle = pcall(qbx.spawnVehicle, {
        model = newVehicle.modelName,
        spawnSource = coords,
        warp = GetPlayerPed(src),
        props = {
            plate = plate
        }
    })

    if not success then
        lib.print.error(('Could not spawn vehicle %s: %s'):format(newVehicle.modelName, netId))
        return
    end

    if not netId or netId == 0 or not vehicle or vehicle == 0 then return end

    if vehicleId then
        Entity(vehicle).state:set('vehicleid', vehicleId, false)
    end

    config.giveKeys(src, plate, vehicle)

    return netId
end

---@param vehicleId integer
---@return boolean
local function isVehicleSpawned(vehicleId)
    local vehicles = GetAllVehicles()
    for i = 1, #vehicles do
        if Entity(vehicles[i]).state.vehicleid == vehicleId then return true end
    end

    return false
end

---Creates and spawns a vehicle the buyer has already paid for. The buyer gets the money back if it cannot be delivered.
---@param buyer table Player
---@param purchase VehiclePurchase
---@return boolean success if the buyer owns the vehicle
function DeliverVehicle(buyer, purchase)
    local src, citizenid = buyer.PlayerData.source, buyer.PlayerData.citizenid
    local vehicleId
    local balance = 0
    local success, result = pcall(function()
        vehicleId = exports.qbx_vehicles:CreatePlayerVehicle({
            model = purchase.model,
            citizenid = citizenid,
        })
        if not vehicleId then return end

        if purchase.finance then
            financeStorage.insertVehicleFinance(vehicleId, purchase.finance)
            balance = purchase.finance.balance
        end

        if exports.qbx_core:GetPlayer(src) then exports.qbx_core:Save(src) end
        exports.qbx_core:Notify(src, locale('success.purchased'), 'success')

        return SpawnVehicle(src, {
            coords = purchase.coords,
            vehicleId = vehicleId
        })
    end)

    if success and result then return true end

    if not success then
        lib.print.error(('Could not deliver vehicle %s to %s: %s'):format(purchase.model, citizenid, result))
    end

    if vehicleId then
        -- A spawn can take over a minute, enough to fetch the vehicle from a depot
        if isVehicleSpawned(vehicleId) then return true end

        if not financeStorage.deleteUndeliveredVehicle(vehicleId, citizenid, balance) then
            exports.qbx_core:Notify(src, locale('error.delivery_depot'), 'error')
            return true
        end
    end

    local isRefunded = PayCharacter(citizenid, purchase.currencyType, purchase.amount, 'vehicle-delivery-refund')
    exports.qbx_core:Notify(src, locale(isRefunded and 'error.delivery_refunded' or 'error.delivery_failed'), 'error')

    return false
end
