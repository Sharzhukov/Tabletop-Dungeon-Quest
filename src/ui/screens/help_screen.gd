extends Control

var _why_box: Label


func _ready() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 36)
	margin.add_theme_constant_override("margin_right", 36)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 32)
	add_child(margin)

	var panel := PanelContainer.new()
	margin.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	panel.add_child(vb)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	vb.add_child(top)

	var back_btn := Button.new()
	back_btn.text = "← Вернуться назад"
	back_btn.custom_minimum_size = Vector2(160, 38)
	back_btn.pressed.connect(func(): AppSession.return_to_previous_screen())
	top.add_child(back_btn)

	var hdr := Label.new()
	hdr.text = "Интерактивный справочник: Правила, Управление и «Почему нельзя?»"
	hdr.add_theme_font_size_override("font_size", 21)
	hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(hdr)

	var settings_btn := Button.new()
	settings_btn.text = "⚙ Настройки экрана и звука"
	settings_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_SETTINGS))
	top.add_child(settings_btn)

	_why_box = Label.new()
	_why_box.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_why_box.modulate = Color(1.0, 0.80, 0.56)
	vb.add_child(_why_box)

	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(tabs)

	tabs.add_child(_make_tab(
		"1. Как играть (Пошагово)",
		"""Добро пожаловать за интерактивный 3D-стол!

ШАГ 1 — Ваш ход (Основная фаза):
• Все искатели начинают у Каменного вестибюля (Входа 0, 0). У вас есть 3 очка движения (ОД), 4 здоровья (ОЗ) и стартовые карты в руке внизу экрана.
• Прямо на 3D-столе вокруг вашей комнаты светятся интерактивные зоны «🔍 Исследовать» и «👣 Войти».
• Наведите мышь на соседнюю свободную клетку — появится полупрозрачный призрачный макет новой комнаты! Нажмите клавишу [R] (или кнопку поворота), чтобы выбрать удобный угол дверей, и кликните ЛЕВОЙ кнопкой мыши по клетке, чтобы выложить тайл и войти в комнату.

ШАГ 2 — Экипировка и карты тактики:
• Внизу экрана расположены ваши карты с цветными рамками по типу.
• Кликните по карте (например, «Дубовый баклер»), чтобы открыть её крупно, и нажмите «Экипировать» (+2 к силе постоянно) или используйте «Свечу обходчика».

ШАГ 3 — Сражение и Окно реакций:
• Нажмите кнопку «⚔ Начать бой с существом» — на столе появится 3D-фигурка противника (например, «Заводной жук», сила 4), и откроется ОКНО РЕАКЦИЙ.
• В окне реакций любой участник может подкинуть боевую карту («Подкладка» +3 или «Щепотка ржавчины» -2) на искателя либо на монстра.
• Когда все участники нажмут «Пас», бой автоматически разрешается: если ваша суммарная сила строго больше силы монстра — вы получаете +1 уровень и новый трофей! При поражении бросается кубик побега (5–6 спасает от урона).

ШАГ 4 — Передача хода:
• Нажмите «Завершить ход →» (или клавишу [Пробел] / [Enter]), чтобы ход перешёл следующему искателю."""
	))

	tabs.add_child(_make_tab(
		"2. Управление мышью и клавишами",
		"""УПРАВЛЕНИЕ НА БЕСКОНЕЧНОМ 3D-СТОЛЕ:

• Левая кнопка мыши (клик по подсвеченной клетке):
  — На пустой соседней клетке «🔍 Исследовать»: выложить новую комнату из стопки и войти в неё.
  — На уже открытой соседней комнате «👣 Войти»: перейти фишкой через проход.
• Левая кнопка мыши (зажать и тянуть) ИЛИ Правая кнопка мыши (зажать и тянуть):
  — Свободное перемещение камеры по бесконечному деревянному столу в любую сторону!
• Клавиши [W] [A] [S] [D] или Стрелки:
  — Плавное перемещение камеры по столу с клавиатуры.
• Средняя кнопка мыши (зажать) или клавиши [Q] / [E]:
  — Плавное вращение ракурса (орбита вокруг центра стола).
• Колесо мыши:
  — Приближение (рассмотреть декор комнаты и фигурки) и отдаление (общий план всего подземелья).
• Клавиша [R]:
  — Повернуть призрачный тайл новой комнаты на 90° перед установкой.
• Клавиша [F]:
  — Мгновенно вернуть камеру к вашей фишке.
• Клавиша [Tab]:
  — Скрыть или показать боковые панели интерфейса для полного обзора 3D-диорамы."""
	))

	tabs.add_child(_make_tab(
		"3. Обозначения карт и проходов",
		"""ТИПЫ ПРОХОДОВ МЕЖДУ КОМНАТАМИ:
• Открытая каменная арка (золотистый порог) — свободный проход за 1 ОД.
• Приоткрытая деревянная дверь — проход за 1 ОД (закрывает прямую видимость).
• Каменный завал / узкий пролом (валуны) — трудный проход за 2 ОД.
• Глухая каменная стена — проход закрыт (нельзя повернуть новую комнату глухой стеной к вашей двери!).

ТИПЫ КАРТ В РУКЕ:
• [СНАРЯЖЕНИЕ] (золотая метка) — надевается в слот в основную фазу вашего хода и даёт постоянный бонус, пока надето.
• [БОЕВАЯ РЕАКЦИЯ] (алая метка) — разыгрывается только во время боя в окне реакций на искателя или существо; действует до конца текущего боя.
• [ТАКТИКА В ХОД] (бирюзовая метка) — одноразовое действие в вашу основную фазу.

СТАТУС ТЕСТОВОГО НАБОРА:
• Текущий пакет (tdq_test_base) содержит авторские демонстрационные комнаты и карточки. Режим «Точные правила» автоматически защищён от запуска на неполном/тестовом каталоге."""
	))


func on_screen_activated() -> void:
	if AppSession.last_rejection_reason.is_empty():
		_why_box.text = "💡 Диагностика «Почему нельзя?»: Последнее действие прошло успешно, отказов правил нет."
	else:
		_why_box.text = "⚠ Почему последнее действие было отклонено правилами: " + AppSession.last_rejection_reason


static func _make_tab(tab_title: String, content: String) -> Control:
	var box := MarginContainer.new()
	box.name = tab_title
	box.add_theme_constant_override("margin_left", 14)
	box.add_theme_constant_override("margin_right", 14)
	box.add_theme_constant_override("margin_top", 12)
	box.add_theme_constant_override("margin_bottom", 12)

	var rtl := RichTextLabel.new()
	rtl.text = content
	rtl.scroll_following = false
	box.add_child(rtl)
	return box
