extends SceneTree

## Smoke test for Wallet + CurrencyPanel (U-key pouch): the pouch
## docks in the inventory book's bottom-left slot, renders live
## Wallet balances as a currency list, and the two panels queue
## behind each other — opening one while the other owns the slot
## plays the sibling's close animation first (_pending_open).
## Bare fixture: scratch save root, one Wallet, one CurrencyPanel,
## one InventoryPanel (needed for the slot-busy checks).

const SCRATCH_ROOT := "user://smoke_currency_panel"

var _frames := 0
var _failures: Array[String] = []
var _wallet: Wallet
var _pouch: CurrencyPanel
var _book: InventoryPanel

func _initialize() -> void:
	FloorSaveSystem.save_root = SCRATCH_ROOT
	_remove_dir_contents(SCRATCH_ROOT)

func _setup() -> void:
	_wallet = Wallet.new()
	_wallet.name = "Wallet"
	root.add_child(_wallet)
	_pouch = CurrencyPanel.new()
	_pouch.name = "CurrencyPanel"
	root.add_child(_pouch)
	_book = InventoryPanel.new()
	_book.name = "InventoryPanel"
	root.add_child(_book)

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 1:
		_setup()
	# Checks run on frame 3 — node _ready/_process need idle frames.
	if _frames == 3:
		_run_checks()
	# Switch bookkeeping is staged across frames: the pending-open
	# fires inside the panel's _process, and node/script process
	# order isn't guaranteed, so asserts keep a frame of margin.
	if _frames == 4:
		_request_book_open()
	if _frames == 5:
		_force_pouch_idle()
	if _frames == 7:
		_assert_book_opened()
		_request_pouch_open()
	if _frames == 8:
		_force_book_idle()
	if _frames == 10:
		_assert_pouch_opened()
		_check_persistence()
	if _frames < 11:
		return false
	if is_instance_valid(_pouch):
		_pouch.queue_free()
	if is_instance_valid(_book):
		_book.queue_free()
	if is_instance_valid(_wallet):
		_wallet.queue_free()
	_report()
	quit()
	return true

func _report() -> void:
	if _failures.is_empty():
		print("CURRENCY_PANEL_SMOKE: OK")
	else:
		print("CURRENCY_PANEL_SMOKE: FAILED (%d)" % _failures.size())
		for failure in _failures:
			print("  FAIL: %s" % failure)

func _remove_dir_contents(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file_name in dir.get_files():
		dir.remove(file_name)
	for sub in dir.get_directories():
		_remove_dir_contents(path.path_join(sub))
		DirAccess.remove_absolute(path.path_join(sub))

func _key(keycode: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	return ev

# ------------------------------------------------------------------
# Checks
# ------------------------------------------------------------------

func _run_checks() -> void:
	# --- Wallet ops + persistence basics ---
	_expect(_wallet.add(&"coins", 302).get("ok", false),
		"add coins should succeed")
	_expect(_wallet.add(&"teeth", 5).get("ok", false),
		"add teeth should succeed")
	_expect(_wallet.balance(&"coins") == 302 \
		and _wallet.balance(&"teeth") == 5,
		"balances should read back what was added")
	_expect(not _wallet.add(&"gold", 1).get("ok", true),
		"unknown currency should fail")
	_expect(not _wallet.remove(&"teeth", 6).get("ok", true),
		"removing more than the balance should fail")
	_expect(_wallet.remove(&"teeth", 2).get("ok", false),
		"removing within the balance should succeed")
	_expect(_wallet.balance(&"teeth") == 3,
		"teeth balance should be 3 after the removal")
	_wallet.add(&"teeth", 2)  # back to 5 for the display assert

	# --- U opens the pouch; the list renders live balances ---
	_pouch._unhandled_input(_key(KEY_U))
	_expect(_pouch.panel_open, "U should open the currency pouch")
	_expect(CurrencyPanel.any_open(self),
		"any_open should report the pouch as open")
	_expect(_pouch._list.get_child_count() == Wallet.CURRENCIES.size(),
		"pouch should render one row per currency, got %d"
		% _pouch._list.get_child_count())
	var rows := _pouch._list.get_children()
	_expect(rows[0].text == "Coins: 3$ 2¢",
		"coins row should render cents as $/¢, got '%s'" % rows[0].text)
	_expect(rows[1].text == "Teeth: 5",
		"teeth row should render the plain count, got '%s'" % rows[1].text)

## I while the pouch owns the slot: the book queues its open and
## the pouch starts its close animation — never both at once.
func _request_book_open() -> void:
	_book._unhandled_input(_key(KEY_I))
	_expect(_book._pending_open,
		"I during pouch-open should queue the book behind the pouch")
	_expect(not _pouch.panel_open,
		"the pouch should start closing when the book is requested")
	_expect(_pouch._anim != CurrencyPanel.Anim.CLOSED \
		or _pouch._anim == CurrencyPanel.Anim.OPENING,
		"pouch close animation should be running")

## Fast-forward: mark the pouch animation finished so the queued
## book open can fire on the next _process tick.
func _force_pouch_idle() -> void:
	_pouch._anim = CurrencyPanel.Anim.CLOSED

func _assert_book_opened() -> void:
	_expect(_book.panel_open,
		"book should open once the pouch slot went idle")
	_expect(not _book._pending_open,
		"book pending flag should clear after opening")

## U while the book owns the slot: symmetric queue — pouch waits
## for the book's close animation, and the LAST hotkey wins.
func _request_pouch_open() -> void:
	_pouch._unhandled_input(_key(KEY_U))
	_expect(_pouch._pending_open,
		"U during book-open should queue the pouch behind the book")
	_expect(not _book.panel_open,
		"the book should start closing when the pouch is requested")

func _force_book_idle() -> void:
	_book._book_anim = InventoryPanel.BookAnim.CLOSED

func _assert_pouch_opened() -> void:
	_expect(_pouch.panel_open,
		"pouch should open once the book slot went idle")
	_expect(not _pouch._pending_open,
		"pouch pending flag should clear after opening")

func _check_persistence() -> void:
	var wallet2 := Wallet.new()
	wallet2.name = "Wallet2"
	root.add_child(wallet2)
	_expect(wallet2.balance(&"coins") == 302 \
		and wallet2.balance(&"teeth") == 5,
		"wallet balances should persist through character.json")
	wallet2.queue_free()
