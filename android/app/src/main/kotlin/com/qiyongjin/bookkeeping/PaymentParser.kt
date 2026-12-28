package com.qiyongjin.bookkeeping

internal const val WECHAT = "com.tencent.mm"
internal const val ALIPAY = "com.eg.android.AlipayGphone"

internal data class Payment(
    val amount: Long,
    val income: Boolean,
    val merchant: String,
    val parent: String,
    val child: String,
    val needsReview: Boolean,
)

// Only explicit payment notices. Never return the original text or sender.
internal object PaymentParser {
    private val skip = Regex("验证码|校验码|动态码|口令|OTP|红包|转账|提现|充值|还款|退款|退回|撤销|失败|待支付|待付款|待收款|将到账|未到账|到账中|预计|申请|请求|付款码|免密开通|优惠券|外币|美元|港币|欧元|日元|[a-zA-Z]+://", RegexOption.IGNORE_CASE)
    private val debit = Regex("支付成功|付款成功|成功支付|成功付款|已支付|已付款|扣款成功|成功扣款|支出提醒|消费成功|支出[：:]|支付凭证|付款凭证")
    private val credit = Regex("收款成功|成功收款|已收款|收款到账|已到账|到账提醒|到账通知|收钱到账|收款[：:]|到账[：:]|收到付款")
    private val amount = Regex("""(?<![\d.,])(?:[¥￥]\s*|人民币\s*)?([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{1,10})(?:\.([0-9]{1,2}))?\s*元?(?![\d.,])""")
    private val shop = Regex("""(?:商户名称|商家名称|商家|商户|收款方)[：:]\s*([^\n，,。；;]{1,40})""")
    private val paidTo = Regex("""(?:向|在)([^\n，,。；;]{1,32}?)(?:成功支付|成功付款|支付|付款|消费)""")
    private val sources = mapOf(
        WECHAT to setOf("微信支付", "微信支付凭证", "微信收款助手", "微信收款商业版"),
        ALIPAY to setOf("支付宝", "支付宝通知", "支付成功", "付款成功", "收款通知", "收钱到账通知", "支付宝收款", "到账提醒", "收款到账通知", "消费提醒", "账单通知"),
    )
    private val categories = listOf(
        Regex("瑞幸|咖啡|星巴克") to ("餐饮" to "咖啡"),
        Regex("美团外卖|饿了么|餐厅|饭店|餐饮|麦当劳|肯德基") to ("餐饮" to ""),
        Regex("滴滴|打车|出租车") to ("交通" to "打车"),
        Regex("地铁") to ("交通" to "地铁"),
        Regex("公交") to ("交通" to "公交"),
        Regex("便利店|美宜佳|超市|全家") to ("购物" to "日用品"),
        Regex("淘宝|天猫|京东|拼多多") to ("购物" to ""),
        Regex("电费|水费") to ("居家" to "水电"),
    )

    private val customDebit = Regex("""(?:支出|消费|扣款|支付|(?<!收到)付款)(?:成功|金额)?[\s：:]*$""")
    private val customCredit = Regex("""(?:收款|入账|到账|收入|存入|收到付款)(?:成功|金额|通知)?[\s：:]*$""")
    private val balance = Regex("""(?:余额|可用额度)[\s：:为]*$""")
    private val uncertain = Regex("密码|安全码|授权码|待收取|待扣款|未入账|未扣款|未收款|预约|即将|取消|应付|应支付|需支付|需付款|提醒您支付|请支付|请付款|请确认|请您|需要支付|满减|优惠|积分|广告|限额|累计|合计|上限|预算|USD|HKD|EUR", RegexOption.IGNORE_CASE)

    private fun money(text: String) = amount.findAll(text).filter {
        val s = it.value.trim()
        s.startsWith("￥") || s.startsWith("¥") || s.startsWith("人民币") || s.endsWith("元")
    }

    private fun cents(value: MatchResult): Long? {
        val n = value.groupValues[1].replace(",", "").toLong() * 100 +
            value.groupValues[2].padEnd(2, '0').toInt()
        return n.takeIf { it in 1L..999999999999L }
    }

    // A bank alert may include a separate available balance. Never infer a merchant from free text.
    private fun customPayment(text: String): Payment? {
        if (uncertain.containsMatchIn(text)) return null
        val value = money(text).filterNot { balance.containsMatchIn(text.substring(0, it.range.first)) }
            .singleOrNull() ?: return null
        val before = text.substring(0, value.range.first)
        val income = customCredit.containsMatchIn(before)
        if (income == customDebit.containsMatchIn(before)) return null
        return Payment(cents(value) ?: return null, income, "", if (income) "其他" else "", "", true)
    }

    fun parse(pkg: String, title: String, body: String, custom: Boolean = false): Payment? {
        if (title.length + body.length > 1024) return null
        val titles = sources[pkg]
        val heading = title.trim()
        val text = when {
            titles == null -> if (custom) "$heading\n$body" else return null
            heading in titles -> "$heading\n$body"
            pkg == WECHAT && heading == "微信" &&
                (body.startsWith("微信支付：") || body.startsWith("微信支付:")) -> body
            pkg == ALIPAY && heading.startsWith("支付宝到账") -> "$heading\n$body"
            else -> return null
        }.replace('　', ' ')
        if (text.length > 1024 || skip.containsMatchIn(text) ||
            text.contains(Regex("待收取|收款码|已取消|未支付|未付款|未成功|尚未|到账失败|支付提醒：请|风险提示|[$]|USD|HKD|EUR"))) return null
        if (titles == null) return customPayment(text)
        val income = credit.containsMatchIn(text) || text.contains("支付宝到账") ||
            text.contains("微信支付收款") || text.contains("二维码收款") || text.contains("微信收款到账")
        if (income == debit.containsMatchIn(text)) return null
        val cents = cents(money(text).singleOrNull() ?: return null) ?: return null
        val merchant = if (income) "" else
            (shop.find(text) ?: paidTo.find(text))?.groupValues?.get(1)?.trim().orEmpty()
                .substringBefore("支付方式").substringBefore("付款方式").trim()
                .takeUnless { it.contains(Regex("""\d{6}|[¥￥]""")) }.orEmpty()
        val category = categories.firstOrNull { it.first.containsMatchIn(merchant) }?.second
        val (parent, child) = if (income) "其他" to "" else category ?: ("" to "")
        val review = parent.isEmpty() || text.contains(Regex("信用卡|储蓄卡|银行卡|尾号|花呗|零钱通|余额宝|分期|银行|亲属卡|组合支付")) ||
            text.contains(Regex("支付凭证|付款凭证")) && !text.contains(Regex("成功|已支付|已付款")) ||
            (pkg == WECHAT && heading == "微信")
        return Payment(cents, income, merchant, parent, child, review)
    }
}
