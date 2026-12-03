// 打开背包读取摩拉，写入日志：[背包快照] 开始 摩拉: 12345678
// 背包任意分类页的左下角都会显示摩拉，位置按 1920x1080 计算（BetterGI 会自动换算分辨率）
(async function () {
    const stage = settings.stage || '开始';
    const readMora = () => {
        const ra = captureGameRegion();
        try {
            const res = ra.findMulti(RecognitionObject.ocr(355, 990, 220, 60));
            let text = '';
            for (let i = 0; i < res.count; i++) text += res[i].text;
            const nums = (text.replace(/[,，\s]/g, '').match(/\d+/g) || []).sort((a, b) => b.length - a.length);
            return { text, num: nums.length && nums[0].length >= 3 ? nums[0] : '' };
        } finally { if (ra.dispose) ra.dispose(); }
    };
    try {
        await genshin.returnMainUi();
        keyPress('B');
        await sleep(1500);
        let r = { text: '', num: '' };
        for (let i = 0; i < 4 && !r.num; i++) {
            r = readMora();
            if (!r.num) await sleep(700);
        }
        if (r.num) log.info(`[背包快照] ${stage} 摩拉: ${r.num}`);
        else log.warn(`[背包快照] ${stage} 没有识别到摩拉（识别结果：${r.text || '空'}）`);
    } catch (e) {
        log.error(`[背包快照] 出错：${e.message}`);
    } finally {
        await genshin.returnMainUi();
    }
})();