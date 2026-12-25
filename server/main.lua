lib.versionCheck('Qbox-project/qbx_vehicleshop')
assert(lib.checkDependency('qbx_core', '1.17.2'), 'qbx_core v1.17.2 or higher is required')
assert(lib.checkDependency('qbx_vehicles', '1.4.1'), 'qbx_vehicles v1.4.1 or higher is required')

local config = require 'config.server'
local sharedConfig = require 'config.shared'
local financeStorage = require 'server.storage'
COREVEHICLES = exports.qbx_core:GetVehiclesByName()
local saleTimeout = {}
local testDrives = {}
local managedTestDriveAuthorizations = {}

local function isAuthorizedSalesperson(source, shop)
    if not shop or shop.type ~= 'managed' or not shop.job then return false end
    local player = exports.qbx_core:GetPlayer(source)
    return player and player.PlayerData.job.name == shop.job
end

---@param data {toVehicle: string, targetVehicle: integer, closestShop: string}
RegisterNetEvent('qbx_vehicleshop:server:swapVehicle', function(data)
    local src = source
    if type(data) ~= 'table' or type(data.toVehicle) ~= 'string' or type(data.closestShop) ~= 'string' or math.type(data.targetVehicle) ~= 'integer' then return end

    local shopId = GetShopZone(src)
    local shop = sharedConfig.shops[shopId]
    if not shop or shopId ~= data.closestShop or not shop.showroomVehicles[data.targetVehicle] then return end
    if shop.type == 'managed' and not isAuthorizedSalesperson(src, shop) then return end
    if not CheckVehicleList(data.toVehicle, shopId) then return end

    TriggerClientEvent('qbx_vehicleshop:client:swapVehicle', -1, {
        toVehicle = data.toVehicle,
        closestShop = shopId,
        targetVehicle = data.targetVehicle,
    })
end)

---@param vehicle string
RegisterNetEvent('qbx_vehicleshop:server:testDrive', function(vehicle)
    if not sharedConfig.enableTestDrive then return end
    local src = source

    local isSpawning = testDrives[src] and not testDrives[src].netId
    if isSpawning or Player(src).state.isInTestDrive then
        return exports.qbx_core:Notify(src, locale('error.testdrive_alreadyin'), 'error')
    end

    local shopId = GetShopZone(src)
    local shop = sharedConfig.shops[shopId]
    if not shop then return end
    if shop.type == 'managed' and not isAuthorizedSalesperson(src, shop) then
        local authorization = managedTestDriveAuthorizations[src]
        managedTestDriveAuthorizations[src] = nil
        if not authorization or authorization.shopId ~= shopId or authorization.vehicle ~= vehicle or authorization.expiresAt < os.time() then return end
    end

    if not CheckVehicleList(vehicle, shopId) then
        return exports.qbx_core:Notify(src, locale('error.notallowed'), 'error')
    end

    local coords = GetClearSpawnArea(shop.vehicleSpawns)
    if not coords then
        return exports.qbx_core:Notify(src, locale('error.no_clear_spawn'), 'error')
    end

    local testDrive = shop.testDrive
    local plate = 'TEST'..lib.string.random('1111')

    local session = {
        endBehavior = testDrive.endBehavior,
        returnLocation = shop.returnLocation
    }
    testDrives[src] = session

    local success, netId = pcall(SpawnVehicle, src, {
        modelName = vehicle,
        coords = coords,
        plate = plate
    })
    local isActive = testDrives[src] == session
    if not success or not netId then
        if not success then lib.print.error(netId) end
        if isActive then testDrives[src] = nil end
        return exports.qbx_core:Notify(src, locale('error.delivery_failed'), 'error')
    end

    if not isActive then
        local entity = NetworkGetEntityFromNetworkId(netId)
        if DoesEntityExist(entity) then DeleteEntity(entity) end
        return
    end

    session.netId = netId
    Player(src).state:set('isInTestDrive', testDrive.limit, true)
    SetTimeout(testDrive.limit * 60000, function()
        if testDrives[src] ~= session then return end
        Player(src).state:set('isInTestDrive', nil, true)
    end)
end)

---@param vehicle string
---@param playerId string|number
RegisterNetEvent('qbx_vehicleshop:server:customTestDrive', function(vehicle, playerId)
    local src = source
    local target = tonumber(playerId) --[[@as number]]
    local shopId = GetShopZone(src)
    local shop = sharedConfig.shops[shopId]
    if not isAuthorizedSalesperson(src, shop) or not CheckVehicleList(vehicle, shopId) then return end

    if not exports.qbx_core:GetPlayer(target) then
        exports.qbx_core:Notify(src, locale('error.Invalid_ID'), 'error')
        return
    end

    if #(GetEntityCoords(GetPlayerPed(src)) - GetEntityCoords(GetPlayerPed(target))) < 3 then
        managedTestDriveAuthorizations[target] = {
            shopId = shopId,
            vehicle = vehicle,
            expiresAt = os.time() + 10,
        }
        TriggerClientEvent('qbx_vehicleshop:client:testDrive', target, { vehicle = vehicle })
    else
        exports.qbx_core:Notify(src, locale('error.playertoofar'), 'error')
    end
end)

AddStateBagChangeHandler('isInTestDrive', nil, function(bagName, _, value)
    if value then return end

    local plySrc = GetPlayerFromStateBagName(bagName)
    if not plySrc then return end
    local testDrive = testDrives[plySrc]
    if not testDrive then return end
    local netId = testDrive.netId
    local endBehavior = testDrive.endBehavior
    if not netId or endBehavior == 'none' then
        testDrives[plySrc] = nil
        return
    end

    local vehicle = NetworkGetEntityFromNetworkId(netId)

    if endBehavior == 'return' then
        local coords = testDrive.returnLocation
        local plyPed = GetPlayerPed(plySrc)
        if #(GetEntityCoords(plyPed) - coords) > 10 then -- don't teleport if they are standing near the spot
            SetEntityCoords(plyPed, coords.x, coords.y, coords.z, false, false, false, false)
        end
        if DoesEntityExist(vehicle) then
            DeleteEntity(vehicle)
        end
    elseif endBehavior == 'destroy' then
        if DoesEntityExist(vehicle) then
            DeleteEntity(vehicle)
        end
    end
    testDrives[plySrc] = nil
end)

AddEventHandler('onResourceStop', function (resourceName)
    if cache.resource ~= resourceName then return end

    for player, _ in pairs(testDrives) do
        Player(player).state:set('isInTestDrive', nil, true)
    end
end)

AddEventHandler('playerDropped', function()
    managedTestDriveAuthorizations[source] = nil
    local testDrive = testDrives[source]
    local vehicle = testDrive and testDrive.netId and NetworkGetEntityFromNetworkId(testDrive.netId)
    if vehicle and DoesEntityExist(vehicle) then DeleteEntity(vehicle) end
    testDrives[source] = nil
end)

---@param vehicle string
RegisterNetEvent('qbx_vehicleshop:server:buyShowroomVehicle', function(vehicle)
    local src = source

    local shopId = GetShopZone(src)
    local shop = sharedConfig.shops[shopId]
    if not shop then return end
    if shop.type ~= 'free-use' or not sharedConfig.enableFreeUseBuy then return end

    if not CheckVehicleList(vehicle, shopId) then
        return exports.qbx_core:Notify(src, locale('error.notallowed'), 'error')
    end

    local coords = GetClearSpawnArea(shop.vehicleSpawns)
    if not coords then
        return exports.qbx_core:Notify(src, locale('error.no_clear_spawn'), 'error')
    end

    local player = exports.qbx_core:GetPlayer(src)
    if not player then return end
    local vehiclePrice = COREVEHICLES[vehicle].price
    local success, currencyType = RemoveMoney(src, vehiclePrice, 'vehicle-bought-in-showroom')
    if not success then
        return exports.qbx_core:Notify(src, locale('error.notenoughmoney'), 'error')
    end

    DeliverVehicle(player, {
        model = vehicle,
        coords = coords,
        amount = vehiclePrice,
        currencyType = currencyType,
    })
end)

---@param src number
---@param target table
---@param price number
---@param downPayment number
---@param vehicle string
---@param coords vector4
---@param finance VehicleFinanceServer?
---@return boolean success
function SellShowroomVehicleTransact(src, target, price, downPayment, vehicle, coords, finance)
    local player = exports.qbx_core:GetPlayer(src)

    local success, currencyType = RemoveMoney(target.PlayerData.source, downPayment, 'vehicle-bought-in-showroom')
    if not success then
        exports.qbx_core:Notify(src, locale('error.notenoughmoney'), 'error')
        return false
    end

    if not DeliverVehicle(target, {
        model = vehicle,
        coords = coords,
        amount = downPayment,
        currencyType = currencyType,
        finance = finance,
    }) then
        exports.qbx_core:Notify(src, locale('error.delivery_failed'), 'error')
        return false
    end

    local commission = qbx.math.round(price * config.commissionRate)
    PayCharacter(player.PlayerData.citizenid, 'bank', commission, 'vehicle-commission')
    exports.qbx_core:Notify(src, locale('success.earned_commission', lib.math.groupdigits(commission)), 'success')

    config.addSocietyFunds(player.PlayerData.job.name, price)

    return true
end

---@param vehicle string
---@param playerId string|number
RegisterNetEvent('qbx_vehicleshop:server:sellShowroomVehicle', function(vehicle, playerId)
    local src = source
    local target = exports.qbx_core:GetPlayer(tonumber(playerId))

    if not target then
        return exports.qbx_core:Notify(src, locale('error.Invalid_ID'), 'error')
    end

    if #(GetEntityCoords(GetPlayerPed(src)) - GetEntityCoords(GetPlayerPed(target.PlayerData.source))) >= 3 then
        return exports.qbx_core:Notify(src, locale('error.playertoofar'), 'error')
    end

    local shopId = GetShopZone(target.PlayerData.source)
    local shop = sharedConfig.shops[shopId]
    if not shop or not isAuthorizedSalesperson(src, shop) then return end

    if not CheckVehicleList(vehicle, shopId) then
        return exports.qbx_core:Notify(src, locale('error.notallowed'), 'error')
    end

    local coords = GetClearSpawnArea(shop.vehicleSpawns)
    if not coords then
        return exports.qbx_core:Notify(src, locale('error.no_clear_spawn'), 'error')
    end

    local vehiclePrice = COREVEHICLES[vehicle].price

    SellShowroomVehicleTransact(src, target, vehiclePrice, vehiclePrice, vehicle, coords)
end)

---The buyer can take minutes to answer, so everything the offer was based on is checked again.
---@param transfer VehicleTransfer
---@return boolean
local function isTransferValid(transfer)
    if transfer.paymentDueAt and transfer.paymentDueAt <= os.time() then return false end

    local finance = sharedConfig.finance.enable and financeStorage.fetchFinancedVehicleEntityById(transfer.row.id) or nil
    local offered = transfer.finance
    if finance?.balance ~= offered?.balance or finance?.paymentamount ~= offered?.paymentamount or finance?.paymentsleft ~= offered?.paymentsleft then return false end

    local seller = exports.qbx_core:GetPlayer(transfer.sellerSource)
    local buyer = exports.qbx_core:GetPlayer(transfer.buyerSource)
    if seller?.PlayerData.citizenid ~= transfer.sellerCitizenId or buyer?.PlayerData.citizenid ~= transfer.buyerCitizenId then return false end

    local vehicle = transfer.vehicle
    if not DoesEntityExist(vehicle) or GetEntityModel(vehicle) ~= transfer.model or GetVehicleNumberPlateText(vehicle) ~= transfer.plate then return false end

    return #(GetEntityCoords(GetPlayerPed(transfer.sellerSource)) - GetEntityCoords(GetPlayerPed(transfer.buyerSource))) <= 5.0
end

---@param row PlayerVehicle
---@param model integer
---@return boolean
local function isStoredModel(row, model)
    local stored = tostring(row.modelName or row.props?.model)
    -- Some scripts store the hash of the model instead of its name
    local hash = math.tointeger(tonumber(stored))
    return joaat(stored) == model or hash ~= nil and hash & 0xFFFFFFFF == model & 0xFFFFFFFF
end

---Changes the owner unless the vehicle changed since the offer or a changeVehicleOwner hook refuses it.
---@param vehicleId integer
---@param state integer
---@param seller string
---@param buyer string
---@return boolean success
local function changeOwner(vehicleId, state, seller, buyer)
    local hasTransfer = pcall(function() return exports.qbx_vehicles.TransferPlayerVehicle end)
    if hasTransfer then
        local success, isTransferred = pcall(function()
            return exports.qbx_vehicles:TransferPlayerVehicle(vehicleId, seller, buyer, state)
        end)
        return success and isTransferred
    end

    if not financeStorage.transferVehicle(vehicleId, state, seller, buyer) then return false end

    -- Older versions of qbx_vehicles run the hooks only together with a change that does not check the old owner
    local success, isAllowed = pcall(function()
        return exports.qbx_vehicles:SetPlayerVehicleOwner(vehicleId, buyer)
    end)
    return not (success and isAllowed == false and financeStorage.transferVehicle(vehicleId, state, buyer, seller))
end

---Moves the vehicle and the money. If one of them cannot be moved, both stay where they were.
---@param transfer VehicleTransfer
---@return string? errorKey set if the vehicle was not transferred
local function completeTransfer(transfer)
    if not isTransferValid(transfer) then return 'error.sale_changed' end

    local vehicleId, state, amount = transfer.row.id, transfer.row.state, transfer.amount
    local seller, buyer = transfer.sellerCitizenId, transfer.buyerCitizenId

    local currencyType
    if amount > 0 then
        local success
        success, currencyType = RemoveMoney(transfer.buyerSource, amount, 'vehicle-bought-from-player')
        if not success then return 'error.buyertoopoor' end
    end

    local function refund()
        if amount > 0 then PayCharacter(buyer, currencyType, amount, 'vehicle-sale-refund') end
        return 'error.sale_changed'
    end

    if not changeOwner(vehicleId, state, seller, buyer) then return refund() end

    if amount == 0 then return end

    if exports.qbx_core:GetPlayer(transfer.buyerSource) then
        exports.qbx_core:Save(transfer.buyerSource)
    end

    if not PayCharacter(seller, currencyType, amount, 'vehicle-sold-to-player') and financeStorage.transferVehicle(vehicleId, state, buyer, seller) then return refund() end
end

---Tells the seller if the buyer declines, leaves or does not answer in time.
---@param sellerId integer
---@param buyerId integer
---@param question string callback name
---@param ... any
---@return boolean isAccepted
local function askBuyer(sellerId, buyerId, question, ...)
    local hasAnswered, answer = pcall(lib.callback.await, question, buyerId, ...)
    if hasAnswered and (answer == true or answer == 'confirm') then return true end

    exports.qbx_core:Notify(sellerId, locale(hasAnswered and 'error.buyerdeclined' or 'error.buyer_no_answer'), 'error')
    return false
end

-- Transfer vehicle to player in passenger seat
lib.addCommand('transfervehicle', {
    help = locale('general.command_transfervehicle'),
    params = {
        {
            name = 'id',
            type = 'playerId',
            help = locale('general.command_transfervehicle_help')
        },
        {
            name = 'amount',
            type = 'number',
            help = locale('general.command_transfervehicle_amount'),
            optional = true
        }
    }
}, function(source, args)
    local buyerId = args.id
    local sellAmount = args.amount or 0

    if math.type(sellAmount) ~= 'integer' or sellAmount < 0 then return end

    if source == buyerId then
        return exports.qbx_core:Notify(source, locale('error.selftransfer'), 'error')
    end
    if saleTimeout[source] then
        return exports.qbx_core:Notify(source, locale('error.sale_timeout'), 'error')
    end
    if buyerId == 0 then
        return exports.qbx_core:Notify(source, locale('error.Invalid_ID'), 'error')
    end

    local ped = GetPlayerPed(source)
    local targetPed = GetPlayerPed(buyerId)
    if targetPed == 0 then
        return exports.qbx_core:Notify(source, locale('error.buyerinfo'), 'error')
    end

    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 then
        return exports.qbx_core:Notify(source, locale('error.notinveh'), 'error')
    end

    local vehicleId = Entity(vehicle).state.vehicleid or exports.qbx_vehicles:GetVehicleIdByPlate(GetVehicleNumberPlateText(vehicle))
    if not vehicleId then
        return exports.qbx_core:Notify(source, locale('error.notowned'), 'error')
    end

    local player = exports.qbx_core:GetPlayer(source)
    local target = exports.qbx_core:GetPlayer(buyerId)
    if not player or not target then
        return exports.qbx_core:Notify(source, locale('error.buyerinfo'), 'error')
    end

    local row = exports.qbx_vehicles:GetPlayerVehicle(vehicleId)
    local isFinanced = sharedConfig.finance.enable and financeStorage.fetchIsFinanced(vehicleId)

    if not row then return end

    if config.finance.preventSelling and isFinanced then
        return exports.qbx_core:Notify(source, locale('error.financed'), 'error')
    end

    local model = GetEntityModel(vehicle)
    if row.citizenid ~= player.PlayerData.citizenid or not isStoredModel(row, model) then
        return exports.qbx_core:Notify(source, locale('error.notown'), 'error')
    end

    if #(GetEntityCoords(ped) - GetEntityCoords(targetPed)) > 5.0 then
        return exports.qbx_core:Notify(source, locale('error.playertoofar'), 'error')
    end

    local paymentDueAt
    local financeData = isFinanced and financeStorage.fetchFinancedVehicleEntityById(vehicleId) or nil
    if isFinanced then
        local minutesLeft = (financeData?.financetime or 0) - GetFinanceSessionTime(source)
        if minutesLeft <= 0 then
            return exports.qbx_core:Notify(source, locale('error.payment_overdue'), 'error')
        end
        financeData.timer = minutesLeft
        paymentDueAt = os.time() + minutesLeft * 60
    end

    local targetcid = target.PlayerData.citizenid
    local plate = GetVehicleNumberPlateText(vehicle)

    saleTimeout[source] = true

    SetTimeout(config.saleTimeout, function()
        saleTimeout[source] = false
    end)

    if financeData and not askBuyer(source, buyerId, 'qbx_vehicleshop:client:confirmFinance', financeData) then return end
    if not askBuyer(source, buyerId, 'qbx_vehicleshop:client:confirmTrade', model, sellAmount) then return end

    local errorKey = completeTransfer({
        sellerSource = source,
        sellerCitizenId = row.citizenid,
        buyerSource = buyerId,
        buyerCitizenId = targetcid,
        amount = sellAmount,
        row = row,
        finance = financeData,
        paymentDueAt = paymentDueAt,
        vehicle = vehicle,
        model = model,
        plate = plate,
    })
    if errorKey then
        exports.qbx_core:Notify(source, locale(errorKey), 'error')
        if errorKey == 'error.sale_changed' then
            exports.qbx_core:Notify(buyerId, locale(errorKey), 'error')
        end
        return
    end

    local sellerMessage = sellAmount > 0 and locale('success.soldfor') .. lib.math.groupdigits(sellAmount) or locale('success.gifted')
    local buyerMessage = sellAmount > 0 and locale('success.boughtfor') .. lib.math.groupdigits(sellAmount) or locale('success.received_gift')

    exports.qbx_core:Notify(source, sellerMessage, 'success')
    exports.qbx_core:Notify(buyerId, buyerMessage, 'success')
    if isFinanced then
        SetHasFinanced(buyerId, true)
        financeStorage.updateVehicleEntityFinanceTime((paymentDueAt - os.time()) // 60 + GetFinanceSessionTime(buyerId), vehicleId)
    end

    if DoesEntityExist(vehicle) then
        config.giveKeys(buyerId, row.props.plate, vehicle)
    end
end)
