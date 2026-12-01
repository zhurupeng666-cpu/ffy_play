## 文件用途：从封存户籍推导待交接产业，审批时核对产权、估值及资金并结清交易。
extends RefCounted


# 奏章队列：列出仍登记在注销户名下的建筑、渔船和失去经营人的道路合同。
static func pending(world: RefCounted) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var closed: Dictionary = {}
	for key: String in world.resident_exits:
		if not world.resident_exits[key]["closed"].is_empty():
			closed[int(key)]=int(world.resident_exits[key]["day"])
	if closed.is_empty():
		return rows
	var assets: Dictionary = world.household_economy["property"]
	for record: Dictionary in world.buildings:
		var id: String = record["id"]
		var owner: int = int(assets.get(id,world.royal_works["homes"].get(id,-1)))
		if not closed.has(owner):
			continue
		var cell: Array = record["cell"]
		var label: String = world.Catalog.find(record["def_id"]).display_name
		var shop: Dictionary = world.Works.quote(world,id)
		var acres: int = int(world.chancery["fields"].get(id,{}).get("acres",0))
		var value: int = acres*14 if record["def_id"]=="b_farm" else (0 if record["def_id"]=="b_fishery" else 80)
		var stake: int = 100 if shop.is_empty() else 100-int(shop["share"])
		if not shop.is_empty():
			value=world.Works.share_price(shop["value"],shop["share"],stake)
		rows.append({"owner":owner,"day":closed[owner],"id":id,"kind":record["def_id"],"label":label+" (%d,%d)" % cell,"acres":acres,"value":value,"stake":stake})
	for owner: int in closed:
		var family: Dictionary = world.household_economy["families"][owner]
		if family["boats"]>0:
			rows.append({"owner":owner,"day":closed[owner],"id":"boats","kind":"boats","label":"渔船 %d 艘" % family["boats"],"acres":0,"value":family["boats"]*95,"stake":100})
		var grain: int = world.pantry.get(str(owner),0)
		if grain>0:
			rows.append({"owner":owner,"day":closed[owner],"id":"pantry","kind":"pantry","label":"封存口粮 %d 份" % grain,"acres":0,"value":grain*world.market_price,"stake":100})
	for order: Dictionary in world.royal_works["roads"]:
		var owner: int = order["owner"]
		if closed.has(owner):
			var cell: Array = order["cell"]
			rows.append({"owner":owner,"day":closed[owner],"id":"road-%d-%d" % cell,"kind":"contract","label":"道路承建 (%d,%d)" % cell,"acres":0,"value":0,"stake":0,"cell":cell.duplicate()})
	return rows


# 资格核验：只向仍有成年人的在籍住户交接，额度及余额现场复核。
static func can_receive(world: RefCounted,row: Dictionary,buyer: int) -> String:
	if buyer<0 or buyer>=world.households.size() or buyer==row["owner"] or world.households[buyer]["adults"]==0:
		return "承接户需有在籍成年人"
	var seller: Dictionary = world.household_economy["families"][row["owner"]]
	var receiver: Dictionary = world.household_economy["families"][buyer]
	var price: int = row["value"]
	if receiver["cash"]<price or seller["cash"]>1000000-price:
		return "买家现款或原户结算额度不足"
	if receiver["land"]+int(row["acres"])>500:
		return "承接后超过 500 亩上限"
	if row["kind"]=="boats" and receiver["boats"]+seller["boats"]>5:
		return "承接后超过 5 艘上限"
	if row["kind"] in world.HouseEconomy.SHOPS:
		for record: Dictionary in world.buildings:
			if record["def_id"] in world.HouseEconomy.SHOPS and world.household_economy["property"].get(record["id"],-1)==buyer:
				return "该户已有营业店铺或店铺工地"
	if row["kind"]=="pantry" and int(world.pantry.get(str(buyer),0))+int(world.pantry.get(str(row["owner"]),0))>20:
		return "承接户粮柜容量不足"
	if row["kind"]=="contract":
		for order: Dictionary in world.royal_works["roads"]:
			if order["owner"]==buyer:
				return "该户已有在手道路合同"
	return ""


# 审批事务：当前报价与提示一致才扣款，产权随同地契转移，股份和库存按建筑 ID 保留。
static func approve(world: RefCounted,expected: Dictionary,buyer: int) -> String:
	var rows: Array[Dictionary] = pending(world)
	if not rows.has(expected):
		return "此项已办理或估值已改变，请重新选择"
	var reason: String = can_receive(world,expected,buyer)
	if not reason.is_empty():
		return reason
	var owner: int = expected["owner"]
	var seller: Dictionary = world.household_economy["families"][owner]
	var receiver: Dictionary = world.household_economy["families"][buyer]
	var key: String = expected["id"]
	if expected["kind"]=="contract":
		if not world.Works.transfer_contract(world,expected["cell"],owner,buyer):
			return "道路已完成或合同已变更"
	elif expected["kind"]=="boats":
		receiver["boats"]+=seller["boats"]
		seller["boats"]=0
	elif expected["kind"]=="pantry":
		world.pantry[str(buyer)]=int(world.pantry.get(str(buyer),0))+int(world.pantry[str(owner)])
		world.pantry.erase(str(owner))
	elif world.royal_works["homes"].has(key):
		world.royal_works["homes"][key]=buyer
	else:
		world.household_economy["property"][key]=buyer
		receiver["land"]+=int(expected["acres"])
		seller["land"]-=int(expected["acres"])
	var price: int = expected["value"]
	receiver["cash"]-=price
	seller["cash"]+=price
	world.Register.assign_homes(world)
	world.post_report("财务","产权交接完成","%s交由%s承接，原户清算款 %d 金。" % [expected["label"],world.household_name(buyer),price])
	return ""
