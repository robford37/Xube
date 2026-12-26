/// Feature switches X's GraphQL endpoints insist on receiving, captured from the live web client.
enum XFeatures {
    static let isLoggedInVariable = "__relay_internal__pv__xclientsfeaturesappviewerisloggedinrelayprovider"

    static let relayProvidedVariables = [
        isLoggedInVariable,
        "__relay_internal__pv__xclientsfeaturestweetcomponentssupplementaryframeenabledrelayprovider",
        "__relay_internal__pv__replydownvoteenabledrelayprovider",
        "__relay_internal__pv__xclientsfeaturestweetcomponentspostctapostctafetchenabledrelayprovider",
        "__relay_internal__pv__xclientsfeaturestweetcomponentsgrokanalyzepostrelayprovider",
        "__relay_internal__pv__xclientsfeaturestranslationgroktranslatedpostenabledrelayprovider",
        "__relay_internal__pv__xclientsfeaturestranslationnoteautotranslationenabledrelayprovider",
        "__relay_internal__pv__brandpartnerlabelenabledrelayprovider",
        "__relay_internal__pv__brandpartnerreviewenabledrelayprovider",
        "__relay_internal__pv__xclientsfeaturestweetcomponentsmediavideochaptersfetchenabledrelayprovider",
        "__relay_internal__pv__brandpartnertaggingenabledrelayprovider",
        "__relay_internal__pv__composerv2enabledrelayprovider",
        "__relay_internal__pv__xclientsfeaturestweetliveeventpostcontextliveeventpostcontextenabledrelayprovider",
        "__relay_internal__pv__xclientsfeaturestweetsportspostcontextenabledrelayprovider",
        "__relay_internal__pv__timelineuserbioautotranslationrelayprovider"
    ]

    static let user: [String: Bool] = [
        "hidden_profile_subscriptions_enabled": true,
        "rweb_tipjar_consumption_enabled": true,
        "responsive_web_graphql_exclude_directive_enabled": true,
        "verified_phone_label_enabled": false,
        "subscriptions_verification_info_is_identity_verified_enabled": true,
        "subscriptions_verification_info_verified_since_enabled": true,
        "highlights_tweets_tab_enabled": true,
        "responsive_web_twitter_article_notes_tab_enabled": true,
        "subscriptions_feature_can_gift_link": true,
        "creator_subscriptions_tweet_preview_api_enabled": true,
        "responsive_web_graphql_skip_user_profile_image_extensions_enabled": false,
        "responsive_web_graphql_timeline_navigation_enabled": true
    ]

    static let timeline: [String: Bool] = [
        "rweb_tipjar_consumption_enabled": true,
        "responsive_web_graphql_exclude_directive_enabled": true,
        "verified_phone_label_enabled": false,
        "creator_subscriptions_tweet_preview_api_enabled": true,
        "responsive_web_graphql_timeline_navigation_enabled": true,
        "responsive_web_graphql_skip_user_profile_image_extensions_enabled": false,
        "communities_web_enable_tweet_community_results_fetch": true,
        "c9s_tweet_anatomy_moderator_badge_enabled": true,
        "articles_preview_enabled": true,
        "responsive_web_edit_tweet_api_enabled": true,
        "graphql_is_translatable_rweb_tweet_is_translatable_enabled": true,
        "view_counts_everywhere_api_enabled": true,
        "longform_notetweets_consumption_enabled": true,
        "responsive_web_twitter_article_tweet_consumption_enabled": true,
        "tweet_awards_web_tipping_enabled": false,
        "creator_subscriptions_quote_tweet_preview_api_enabled": false,
        "freedom_of_speech_not_reach_fetch_enabled": true,
        "standardized_nudges_misinfo": true,
        "tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled": true,
        "rweb_video_timestamps_enabled": true,
        "longform_notetweets_rich_text_read_enabled": true,
        "longform_notetweets_inline_media_enabled": true,
        "responsive_web_enhance_cards_enabled": false,
        "profile_label_improvements_pcf_label_in_post_enabled": false,
        "rweb_video_screen_enabled": false,
        "premium_content_api_read_enabled": false,
        "responsive_web_grok_analyze_button_fetch_trends_enabled": false,
        "responsive_web_grok_analyze_post_followups_enabled": false,
        "responsive_web_jetfuel_frame": false,
        "responsive_web_grok_share_attachment_enabled": false,
        "responsive_web_grok_show_grok_translated_post": false,
        "responsive_web_grok_analysis_button_from_backend": false,
        "responsive_web_grok_image_annotation_enabled": false,
        "responsive_web_grok_imagine_annotation_enabled": false,
        "responsive_web_grok_community_note_auto_translation_enabled": false,
        "responsive_web_profile_redirect_enabled": false
    ]
}
