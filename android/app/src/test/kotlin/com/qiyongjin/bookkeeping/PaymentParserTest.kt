package com.qiyongjin.bookkeeping

import org.junit.Assert.*
import org.junit.Test

class PaymentParserTest {
    @Test fun paymentAndMerchant() {
        val pay = PaymentParser.parse(WECHAT, "微信支付", "支付成功 ¥25.03\n商户名称：美宜佳便利店\n支付方式：微信零钱")!!
        assertEquals(2503L, pay.amount)
        assertEquals("美宜佳便利店", pay.merchant)
        assertEquals("日用品", pay.child)
        assertFalse(pay.income)
        assertFalse(pay.needsReview)
        val taxi = PaymentParser.parse(ALIPAY, "支付宝", "你已向滴滴出行成功付款18.80元")!!
        assertEquals("打车", taxi.child)
        assertEquals(1880L, taxi.amount)
    }

    @Test fun receivedAndUncertain() {
        val p = PaymentParser.parse(ALIPAY, "支付宝", "支付宝到账1,234.5元")!!
        assertEquals(123450L, p.amount)
        assertTrue(p.income)
        assertTrue(PaymentParser.parse(WECHAT, "微信收款助手", "微信收款到账0.01元")!!.income)
        assertTrue(PaymentParser.parse(WECHAT, "微信支付", "支付成功￥45.00 商户：瑞幸 付款方式：银行卡")!!.needsReview)
        assertTrue(PaymentParser.parse(ALIPAY, "支付成功", "￥10.00")!!.needsReview)
    }

    @Test fun ignoreUnsafeMessages() {
        val text = "支付成功 ¥2.00"
        assertNull(PaymentParser.parse("unknown", "微信支付", text))
        assertNull(PaymentParser.parse(WECHAT, "家人群", text))
        for (body in listOf("验证码 123456 $text","收到一条新消息","$text 银行卡余额90元",
            "付款成功 0元", "支付成功￥5.999","支付成功 9美元","转账已到账500元",
            "还款支付成功20元","退款到账通知12元","支付失败 25元","提现已到账20元",
            "支付成功 订单号14567","支付成功 25元，收款到账25元")) {
            assertNull(body, PaymentParser.parse(WECHAT,"微信支付",body))
        }
    }
}
