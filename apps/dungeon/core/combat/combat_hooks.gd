extends RefCounted
## 战斗效果钩子：供悖论/饰品/肉鸽效果挂接。
## 钩子签名：func(engine, ctx: Dictionary) -> void；ctx 内字段约定见 README。

var _hooks: Dictionary = {}


func register(hook_name: String, callback: Callable) -> void:
	if not _hooks.has(hook_name):
		_hooks[hook_name] = []
	_hooks[hook_name].append(callback)


func unregister(hook_name: String, callback: Callable) -> void:
	if _hooks.has(hook_name):
		_hooks[hook_name].erase(callback)


func run(engine, hook_name: String, ctx: Dictionary) -> Dictionary:
	if not _hooks.has(hook_name):
		return ctx
	for callback in _hooks[hook_name]:
		if callback.is_valid():
			callback.call(engine, ctx)
	return ctx


func has_hook(hook_name: String) -> bool:
	return _hooks.has(hook_name) and not (_hooks[hook_name] as Array).is_empty()
