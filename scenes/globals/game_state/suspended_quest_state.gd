# SPDX-FileCopyrightText: The Threadbare Authors
# SPDX-License-Identifier: MPL-2.0
class_name SuspendedQuestState
extends Resource
## [QuestState] and [PerSceneState] for a quest that was started then abandoned.

@export var quest: QuestState
@export var scene: PerSceneState


func _init(quest_state: QuestState = null, scene_state: PerSceneState = null) -> void:
	quest = quest_state
	scene = scene_state


## Return this state as a JSON-compatible value, so this StoryQuest, played as
## an external StoryQuest of Threadbare, can send it to the game that embeds
## it. Only the plain values are kept: the quest is the one of the StoryQuest,
## so it's left out.
func to_json_data() -> Variant:
	var items: Array[String] = []
	for item: InventoryItem in quest.inventory.items:
		items.append(item.type_name())
	var data := {
		"facts": quest.facts,
		"challenge_start_scene": quest.challenge_start_scene,
		"lives": quest.player.lives,
		"abilities": quest.player.abilities,
		"inventory": items,
		"scene":
		{
			"path": scene.path,
			"spawn_point": str(scene.spawn_point),
			"intro_dialogue_shown": scene.intro_dialogue_shown,
		},
	}
	return JSON.from_native(data)


## Return the state from [param json_data], made by [method to_json_data], for
## [param story_quest]. Return null if it isn't valid. Objects are never
## decoded, because the data comes from another page.
static func from_json_data(json_data: Variant, story_quest: Quest) -> SuspendedQuestState:
	var data: Variant = JSON.to_native(json_data)
	if data is not Dictionary or data.get("scene") is not Dictionary:
		return null
	var scene_data: Dictionary = data["scene"]
	var scene_path := str(scene_data.get("path", ""))
	if not ResourceLoader.exists(scene_path, "PackedScene"):
		return null

	var player_state := PlayerState.new()
	player_state.lives = int(data.get("lives", PlayerState.MAX_LIVES))
	player_state.abilities = int(data.get("abilities", 0))

	var quest_state := QuestState.new(story_quest, player_state)
	var facts: Variant = data.get("facts")
	if facts is Dictionary:
		for key: Variant in facts:
			if key is String:
				quest_state.facts[key] = facts[key]
	var challenge_start_scene := str(data.get("challenge_start_scene", ""))
	if ResourceLoader.exists(challenge_start_scene, "PackedScene"):
		quest_state.challenge_start_scene = challenge_start_scene

	var items: Variant = data.get("inventory")
	if items is Array:
		for type_name: Variant in items:
			var type_key := str(type_name).to_upper()
			if InventoryItem.ItemType.has(type_key):
				quest_state.inventory.items.append(
					InventoryItem.with_type(InventoryItem.ItemType[type_key])
				)

	var scene_state := PerSceneState.new(scene_path)
	scene_state.spawn_point = NodePath(str(scene_data.get("spawn_point", "")))
	scene_state.intro_dialogue_shown = bool(scene_data.get("intro_dialogue_shown", false))
	return SuspendedQuestState.new(quest_state, scene_state)
