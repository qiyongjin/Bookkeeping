package com.qiyongjin.bookkeeping

fun main() {
    run {
        val pay = PaymentParser.parse(WECHAT, "微信支付", "支付成功 ¥25.03\n商户名称：美宜佳便利店\n支付方式：微信零钱")!!
        check(pay.amount == 2503L)
        check(pay.merchant == "美宜佳便利店")
        check(pay.child == "日用品")
        check(!pay.income && !pay.needsReview)
        val taxi = PaymentParser.parse(ALIPAY, "支付宝", "你已向滴滴出行成功付款18.80元")!!
        check(taxi.child == "打车")
        check(taxi.amount == 1880L)
    }

    run {
        val p = PaymentParser.parse(ALIPAY, "支付宝", "支付宝到账1,234.5元")!!
        check(p.amount == 123450L && p.income)
        check(PaymentParser.parse(WECHAT, "微信收款助手", "微信收款到账0.01元")!!.income)
        check(PaymentParser.parse(WECHAT, "微信支付", "支付成功￥45.00 商户：瑞幸 付款方式：银行卡")!!.needsReview)
        check(PaymentParser.parse(ALIPAY, "支付成功", "￥10.00")!!.needsReview)
    }

    run {
        fun bank(text: String) = PaymentParser.parse("example.bank", "动账提醒", text, custom = true)
        val debit = bank("您尾号1234的账户消费人民币25.08元，余额1,000.00元")!!
        check(debit.amount == 2508L && !debit.income && debit.needsReview && debit.merchant.isEmpty())
        val salary = bank("工资入账人民币9,800.01元，可用余额为11500.21元")!!
        check(salary.income && salary.amount == 980001L && salary.needsReview)
        check(bank("收款到账 18元")!!.income)
        check(bank("收到付款 13元")!!.income)
        check(PaymentParser.parse("example.pay", "支付成功", "￥6.00", true)!!.amount == 600L)
        check(PaymentParser.parse(WECHAT, "聊天", "已支付￥6.00", true) == null)
        for (body in listOf("当前余额800元", "验证码 123456，支付100元", "请付款55元",
            "消费50元，入账90元", "退款到账125元", "扣款失败 90元", "支付金额：订单号2345",
            "预计收入1000元", "消费0元", "收入25美元", "尾号0000余额10元", "支付成功12.345元",
            "本月累计支出600元", "未入账10元", "请您支付50元")) {
            check(bank(body) == null) { body }
        }
    }

    run {
        val text = "支付成功 ¥2.00"
        check(PaymentParser.parse("unknown", "微信支付", text) == null)
        check(PaymentParser.parse(WECHAT, "家人群", text) == null)
        for (body in listOf("验证码 123456 $text","收到一条新消息","$text 银行卡余额90元",
            "付款成功 0元", "支付成功￥5.999","支付成功 9美元","转账已到账500元",
            "还款支付成功20元","退款到账通知12元","支付失败 25元","提现已到账20元",
            "支付成功 订单号14567","支付成功 25元，收款到账25元")) {
            check(PaymentParser.parse(WECHAT,"微信支付",body) == null) { body }
        }
    }
}
