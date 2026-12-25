---@param vehicleId integer
---@param vehicleFinance VehicleFinanceServer
local function insertVehicleFinance(vehicleId, vehicleFinance)
    MySQL.insert.await('INSERT INTO vehicle_financing (vehicleId, balance, paymentamount, paymentsleft, financetime) VALUES (?, ?, ?, ?, ?)', {
        vehicleId,
        vehicleFinance.balance,
        vehicleFinance.payment,
        vehicleFinance.paymentsLeft,
        vehicleFinance.timer
    })
end

---Deletes a new vehicle unless its owner has already stored, listed, sold, passed it on or made a finance payment.
---@param vehicleId integer
---@param citizenId string
---@param balance number still owed when the vehicle was created
---@return boolean success
local function deleteUndeliveredVehicle(vehicleId, citizenId, balance)
    local success, affectedRows = pcall(MySQL.update.await, 'DELETE FROM player_vehicles WHERE id = ? AND citizenid = ? AND state = 0 AND COALESCE((SELECT balance FROM vehicle_financing WHERE vehicleId = player_vehicles.id), 0) = ?', {
        vehicleId,
        citizenId,
        balance
    })
    return success and affectedRows == 1
end

---@param time number
---@param vehicleId integer
local function updateVehicleEntityFinanceTime(time, vehicleId)
    MySQL.update('UPDATE vehicle_financing SET financetime = ? WHERE vehicleId = ?', { time, vehicleId })
end

---@param vehicleFinance VehicleFinanceServer
---@param vehicleId number
local function updateVehicleFinance(vehicleFinance, vehicleId)
    if vehicleFinance.balance == 0 then
        MySQL.query('DELETE FROM vehicle_financing WHERE vehicleId = ?', { vehicleId })
    else
        MySQL.update('UPDATE vehicle_financing AS vf INNER JOIN player_vehicles AS pv ON vf.vehicleId = pv.id SET vf.balance = ?, vf.paymentamount = ?, vf.paymentsleft = ?, vf.financetime = ? WHERE pv.id = ?', {
            vehicleFinance.balance,
            vehicleFinance.payment,
            vehicleFinance.paymentsLeft,
            vehicleFinance.timer,
            vehicleId
        })
    end
end

---@param id integer
---@return VehicleFinancingEntity
local function fetchFinancedVehicleEntityById(id)
    return MySQL.single.await('SELECT * FROM vehicle_financing WHERE vehicleId = ? AND balance > 0 AND financetime > 1 LIMIT 1', { id })
end

---@param vehicleId integer
---@return boolean
local function fetchIsFinanced(vehicleId)
    return MySQL.scalar.await('SELECT 1 FROM vehicle_financing WHERE vehicleId = ? AND balance > 0 LIMIT 1', { vehicleId }) ~= nil
end

---@param citizenId string
---@return boolean
local function hasFinancedVehicles(citizenId)
    return MySQL.scalar.await('SELECT 1 FROM vehicle_financing AS vf INNER JOIN player_vehicles AS pv ON pv.id = vf.vehicleId WHERE pv.citizenid = ? AND vf.balance > 0 LIMIT 1', { citizenId }) ~= nil
end

---@param citizenId string
---@return JoinedVehicleFinancingEntity[]
local function fetchFinancedVehicleEntitiesByCitizenId(citizenId)
    return MySQL.query.await('SELECT vf.*, pv.plate FROM vehicle_financing AS vf INNER JOIN player_vehicles AS pv ON pv.citizenid = ? WHERE vf.vehicleId = pv.id AND vf.balance > 0', { citizenId })
end

---Changes the owner only if the vehicle still belongs to `oldOwner` and was not stored, listed or impounded in the meantime.
---@param vehicleId integer
---@param state integer
---@param oldOwner string
---@param newOwner string
---@return boolean success
local function transferVehicle(vehicleId, state, oldOwner, newOwner)
    local success, affectedRows = pcall(MySQL.update.await, 'UPDATE player_vehicles SET citizenid = ?, license = (SELECT license FROM players WHERE citizenid = ?) WHERE id = ? AND citizenid = ? AND state <=> ?', {
        newOwner,
        newOwner,
        vehicleId,
        oldOwner,
        state
    })
    return success and affectedRows == 1
end

---@param citizenId string
---@param currencyType 'cash'|'bank'
---@param amount number
---@return boolean success
local function addOfflineMoney(citizenId, currencyType, amount)
    local query = "UPDATE players SET money = JSON_SET(money, '$.%s', JSON_VALUE(money, '$.%s') + ?) WHERE citizenid = ?"
    local success, affectedRows = pcall(MySQL.update.await, query:format(currencyType, currencyType), { amount, citizenId })
    return success and affectedRows == 1
end

return {
    insertVehicleFinance = insertVehicleFinance,
    deleteUndeliveredVehicle = deleteUndeliveredVehicle,
    updateVehicleEntityFinanceTime = updateVehicleEntityFinanceTime,
    updateVehicleFinance = updateVehicleFinance,
    fetchFinancedVehicleEntityById = fetchFinancedVehicleEntityById,
    fetchIsFinanced = fetchIsFinanced,
    hasFinancedVehicles = hasFinancedVehicles,
    fetchFinancedVehicleEntitiesByCitizenId = fetchFinancedVehicleEntitiesByCitizenId,
    transferVehicle = transferVehicle,
    addOfflineMoney = addOfflineMoney,
}