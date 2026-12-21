package tv.vizbee.demo.model

object VideoStoreFactory {

    // get main video store list
    val mainVideoStoreList: List<VideoItem>
        get() = listOf(
            VideoItem(
                "Elephants Dream",
                "Free HLS video",
                "elephants",
                false,
                "https://d2zihajmogu5jn.cloudfront.net/elephantsdream/hls/ed_hd.m3u8",
                "https://s3.amazonaws.com/vizbee/images/demoapp/elephants_dream.jpg",
                "HLS"
            ),
            VideoItem(
                "Tears of Steel",
                "Thousands of years ago, five African tribes war over a meteorite containing the metal vibranium. One warrior ingests a heart-shaped herb affected by the metal and gains superhuman abilities, becoming the first Black Panther.",
                "tears",
                false,
                "https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8",
                "https://s3.amazonaws.com/vizbee/images/demoapp/20732e42e9cec9dcf99dc305cb6615e3.jpg",
                "HLS"
            ),
            VideoItem(
                "Akamai Live Stream",
                "Live stream subtitle",
                "akamai-live-stream",
                true,
                "https://ireplay.tv/test/blender.m3u8",
                "https://chiefit.me/wp-content/uploads/2018/04/Akamai-Logo835x396.jpg",
                "Live"
            ),
            VideoItem(
                "Sintel",
                "sintel",
                false,
                "https://www.peach.themazzone.com/durian/movies/sintel-1280-surround.mp4",
                "https://s3.amazonaws.com/vizbee/images/demoapp/sintel.jpg",
                ""
            )
        )
}