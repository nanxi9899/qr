# Qnap Recovery

This project is a system for qnap’s preinstallation and recovery environment.


### 1: Disclaimer

* 硬盘有价，数据无价，任何对引导的修改都是有风险的，本人/组织不承担数据丢失的责任。本工具仅用作学习交流，严禁用于商业用途。
----
* Hardware/hard-drives are priced whilst data are priceless, any user-specific custom modification of the tested & prebuilt bootloader images could potentially cause irreversible data destruction towards your local machine. Us, as (RROrg) are not responsibly liable for damage nor personal loss of any types. The project with its affiliation is released for educational and learning purpose only, commercial application of the software is strictly prohibited.



## 5: Contributing

  * The following is a roughly truncated guide to involve in project localization for internationalization.

  ```shell
  # If deletion nor addition proces of code hunk is not required, comply with the following process
  sudo apt install gettext
  git clone https://github.com/rrorg/qr.git
  cd files/initrd/opt/qr
  xgettext -L Shell --keyword=TEXT *.sh -o lang/qr.pot
  sed -i 's/charset=CHARSET/charset=UTF-8/' lang/qr.pot
  # If you have to replace certain language string of the project, please suggest and modify translation changes within each correlated PO file
  mkdir -p lang/zh_CN/LC_MESSAGES
  msginit -i lang/qr.pot -l zh_CN.UTF-8 -o lang/zh_CN/LC_MESSAGES/qr.po
  # Update translation files
  for I in $(find lang -path *qr.po); do msgmerge --width=256 -U ${I} lang/qr.pot; done
  # This formatting process will be automatically conducted during packaging.
  for I in $(find lang -path *qr.po); do msgfmt ${I} -o ${I/.po/.mo}; done
  ```

- PRs of new language translations towards the project is welcomed with appreciation.

- Community maintainers of each supporting list of languages are accredited below.

  - `en_US`: `@rrorg`
  - `zh_CN`: `@rrorg`


### 6: Acknowledgment & Credits

- [ARPL](https://github.com/fbelavenuto/arpl): `@fbelavenuto`
- Framework:
  - [Buildroot](https://github.com/buildroot/buildroot)
  - [Eudev](https://github.com/eudev-project/eudev)
  - [Grub](https://git.savannah.gnu.org/git/grub)

### 7: Links & Community

#### 7.1: Group

- `QQ群1: 130359406` [`点击加入QQ群`](https://qm.qq.com/q/nGPjjYHSL)
- `QQ群2: 130359487` [`点击加入QQ群`](https://qm.qq.com/q/Js5Fvplxei)
- `QQ Channel: RROrg` [`点击加入QQ频道`](https://pd.qq.com/s/aklqb0uij)
- `Telegram Channel: RROrg` [`Click to join`](https://t.me/RR_Org)

### 7: Sponsoring

- <img src="https://raw.githubusercontent.com/wjz304/wjz304/master/my/buymeacoffee.png" width="700">

### 8: License

- [GPL-V3](https://github.com/RROrg/qr/blob/main/LICENSE)
