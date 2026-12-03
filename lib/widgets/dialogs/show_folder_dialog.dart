import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/utils/get_localizations.dart';
import 'package:iris/utils/path_conv.dart';
import 'package:iris/utils/platform.dart';
import 'package:path/path.dart' as p;

Future<void> showFolderDialog(BuildContext context,
        {LocalStorage? storage}) async =>
    await showDialog<void>(
        context: context,
        builder: (BuildContext context) => LocalDialog(storage: storage));

class LocalDialog extends HookWidget {
  const LocalDialog({
    super.key,
    this.storage,
  });
  final LocalStorage? storage;

  @override
  Widget build(BuildContext context) {
    final t = getLocalizations(context);
    final bool isEdit = storage != null &&
        (useStorageStore().state.storages.contains(storage!));
    final type = useState(storage?.type ?? StorageType.internal);
    final name = useState(storage?.name ?? '');
    final basePath = useState(storage?.basePath ?? []);

    final isTested = useState(true);

    final isValid =
        name.value.trim().isNotEmpty && basePath.value.isNotEmpty;

    void add() {
      useStorageStore().addStorage(
        LocalStorage(
          // 每条本地文件夹都要有自己的 id：全用 'local' 时删一条会连带删掉
          // 其它本地文件夹与它们的收藏。
          id: newLocalStorageId(),
          type: type.value,
          name: name.value,
          basePath: basePath.value,
        ),
      );
    }

    void update() {
      useStorageStore().updateStorage(
        useStorageStore().state.storages.indexOf(storage! as Storage),
        LocalStorage(
          // 编辑保留原 id：收藏/历史/播放队列都按 id 关联。
          id: storage!.id,
          type: type.value,
          name: name.value,
          basePath: basePath.value,
        ),
      );
    }

    return AlertDialog(
      title: Text(isEdit ? t.edit_folder : t.add_folder),
      content: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(8.0),
          child: Form(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: t.name,
                  ),
                  initialValue: name.value,
                  onChanged: (value) => name.value = value.trim(),
                ),
                const SizedBox(height: 16.0),
                TextFormField(
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: t.path,
                  ),
                  initialValue: p.normalize(basePath.value.join('/')),
                  onChanged: (value) => basePath.value = pathConv(value),
                  readOnly: isAndroid &&
                      basePath.value.isNotEmpty &&
                      basePath.value[0].startsWith('content://'),
                ),
                const SizedBox(height: 16.0),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context, 'Cancel'),
          child: Text(t.cancel),
        ),
        TextButton(
          onPressed: isTested.value && isValid
              ? () {
                  Navigator.pop(context, 'OK');
                  isEdit ? update() : add();
                }
              : null,
          child: Text(isEdit ? t.save : t.add),
        ),
      ],
    );
  }
}
