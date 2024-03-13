# Qnap Recovery

This project is a system for qnap’s preinstallation and recovery environment.

## 免责声明 - Disclaimer
* 硬盘有价，数据无价，任何对引导的修改都是有风险的，本人不承担数据丢失的责任。
* 本工具仅用作学习交流，严禁用于商业用途。
----
* The hard drive has a price, but the data is priceless. Any modification to the bootloader is risky. I will not be responsible for data loss.
* This tool is only for learning and communication, and commercial use is strictly prohibited.


### 鸣谢 - Credits
* Arpl: @fbelavenuto
  * https://github.com/fbelavenuto/arpl
* Framework:
  * https://github.com/buildroot/buildroot
  * https://github.com/eudev-project/eudev


## 翻译 - Translation
* 其他语言的翻译 - Language translation work:
    ```shell
    # If it does not involve adding or deleting, the following process is not required.
    sudo apt install gettext
    git clone https://github.com/wjz304/qr.git
    cd files/initrd/opt/qr
    xgettext -L Shell --keyword=TEXT *.sh -o lang/qr.pot
    sed -i 's/charset=CHARSET/charset=UTF-8/' lang/qr.pot
    # You need to replace the language you need and translate the po file.
    mkdir -p lang/zh_CN/LC_MESSAGES
    msginit -i lang/qr.pot -l zh_CN.UTF-8 -o lang/zh_CN/LC_MESSAGES/qr.po
    # This process will be automatically processed during packaging.
    msgfmt lang/zh_CN/LC_MESSAGES/qr.po -o lang/zh_CN/LC_MESSAGES/qr.mo
    ```
* I am not proficient in language, and even my English is very poor. 
  Developers who are familiar with various languages are welcome to submit PR.

* Translation maintenance personnel:
   * en_US: @wjz304
   * zh_CN: @wjz304
   * zh_HK: @wjz304


## Group
* `QQ群1: 130359406` [`点击加入QQ群`](https://qm.qq.com/q/nGPjjYHSL)
* `QQ群2: 130359487` [`点击加入QQ群`](https://qm.qq.com/q/Js5Fvplxei)
* `QQ Channel: RROrg` [`点击加入QQ频道`](https://pd.qq.com/s/aklqb0uij)
* `TG Channel: RROrg` [`Click to join`](https://t.me/RR_Org)

## 打赏一下
* * <img src="https://raw.githubusercontent.com/wjz304/wjz304/master/my/20220908134226.jpg" width="400">



